-- This file is part of the LrMediaWiki project and distributed under the terms
-- of the MIT license (see LICENSE.txt file in the project root directory or
-- [0]).  See [1] for more information about LrMediaWiki.
--
-- Copyright (C) 2014 by the LrMediaWiki team (see CREDITS.txt file in the
-- project root directory or [2])
--
-- [0]  <https://raw.githubusercontent.com/ireas/LrMediaWiki/master/LICENSE.txt>
-- [1]  <https://commons.wikimedia.org/wiki/Commons:LrMediaWiki>
-- [2]  <https://raw.githubusercontent.com/ireas/LrMediaWiki/master/CREDITS.txt>

-- Code status:
-- doc:   partly
-- i18n:  complete

local LrErrors = import 'LrErrors'
local LrHttp = import 'LrHttp'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'
local LrXml = import 'LrXml'

local JSON = require 'JSON'
local Info = require 'Info'
local MediaWikiUtils = require 'MediaWikiUtils'

local MediaWikiApi = {
	-- <client>/<version> (<contact>), the format of Wikimedia's User-Agent policy.
	userAgent = string.format('LrMediaWiki2/%d.%d.%d (https://github.com/krichel89/LrMediaWiki2)',
		Info.VERSION.major, Info.VERSION.minor, Info.VERSION.revision),
	apiPath = nil,
	githubApiVersion = 'https://api.github.com/repos/krichel89/LrMediaWiki2/releases',
	cachedEditToken = nil, -- cached CSRF token to avoid repeated token requests
	-- OAuth 2.0 bearer token for the current session. nil = classic
	-- username/password login. Set by MediaWikiInterface.prepareUpload.
	accessToken = nil,
}

function MediaWikiApi.setAccessToken(token)
	MediaWikiApi.accessToken = token
	-- A bearer token identifies a different user than a previous cookie
	-- session might have, so any cached CSRF token is worthless now.
	MediaWikiApi.cachedEditToken = nil
end

-- Appends the OAuth Authorization header to a header list, if a token is set.
-- SECURITY: only ever call this for requests that go to MediaWikiApi.apiPath –
-- never for the GitHub version check, which must not see the token.
function MediaWikiApi.addAuthHeader(requestHeaders)
	if MediaWikiApi.accessToken and MediaWikiApi.accessToken ~= '' then
		requestHeaders[#requestHeaders + 1] = {
			field = 'Authorization',
			value = 'Bearer ' .. MediaWikiApi.accessToken,
		}
	end
	return requestHeaders
end

function MediaWikiApi.httpError(status)
	LrErrors.throwUserError(LOC("$$$/LrMediaWiki/Api/HttpError=Received HTTP status ^1.", status))
end

-- Keys whose values must never be written to the log file.
local SENSITIVE_KEYS = {
	password = true,
	lgpassword = true,
	token = true,
	logintoken = true,
	lgtoken = true,
}

-- Build a log-safe representation of the request arguments (values of
-- sensitive keys are replaced by '***'). The actual HTTP request is NOT
-- affected; this string is only used for tracing.
local function redactedArguments(arguments)
	local parts = {}
	for key, value in pairs(arguments) do
		if SENSITIVE_KEYS[key] then
			value = '***'
		end
		parts[#parts + 1] = tostring(key) .. '=' .. tostring(value)
	end
	return table.concat(parts, '&')
end

-- Mask token values in server responses before tracing (e.g.
-- logintoken="..." / csrftoken="..." in the XML result).
local function redactedResponse(body)
	if type(body) ~= 'string' then
		return body
	end
	return (body:gsub('(%a*token=")[^"]*(")', '%1***%2'))
end

function MediaWikiApi.mediaWikiError(code, info)
	if code == 'assertuserfailed' then
		LrErrors.throwUserError(LOC("$$$/LrMediaWiki/Api/LoginLost=The login to the wiki has been lost, the wiki refused the change. Please log in again and repeat it."))
	end
	LrErrors.throwUserError(LOC("$$$/LrMediaWiki/Api/MediaWikiError=The MediaWiki error ^1 occured: ^2", code, info))
end

--- URL-encode a string according to RFC 3986.
-- Based on http://lua-users.org/wiki/StringRecipes
-- @param str the string to encode
-- @return the URL-encoded string
function MediaWikiApi.urlEncode(str)
	if str then
		str = string.gsub(str, '\n', '\r\n')
		str = string.gsub (str, '([^%w %-%_%.%~])',
			function(c) return string.format('%%%02X', string.byte(c)) end)
		str = string.gsub(str, ' ', '+')
	end
	return str
end

--- Convert HTTP arguments to a URL-encoded request body.
-- @param arguments (table) the arguments to convert
-- @return (string) a request body created from the URL-encoded arguments
function MediaWikiApi.createRequestBody(arguments)
	local body = nil
	for key, value in pairs(arguments) do
		if body then
			body = body .. '&'
		else
			body = ''
		end
		body = body .. MediaWikiApi.urlEncode(key) .. '=' .. MediaWikiApi.urlEncode(value)
	end
	return body or ''
end

function MediaWikiApi.parseXmlDom(xmlDomInstance)
	local value = nil
	if xmlDomInstance:type() == 'element' then
		value = {}
		for key, attribute in pairs(xmlDomInstance:attributes()) do
			value[key] = attribute.value
		end
		local textContent = ''
		for i = 1, xmlDomInstance:childCount() do
			local child = xmlDomInstance:childAtIndex(i)
			local childName = child:name()
			-- A text node may report no name or an EMPTY name (not verified
			-- which one Lightroom/Windows does); only a real name is an
			-- element. Otherwise the text was filed under the key '' and the
			-- page text read back as empty.
			if childName and childName ~= '' then
				value[childName] = MediaWikiApi.parseXmlDom(child)
			elseif child:type() == 'text' then
				-- Accumulate text nodes into a special key
				textContent = textContent .. (child:text() or '')
			end
		end
		-- Store accumulated text content under '*' (like MediaWiki XML convention)
		if textContent ~= '' then
			value['*'] = textContent
		end
	elseif xmlDomInstance:type() == 'text' then
		value = xmlDomInstance:text()
	end
	return value
end

-- Wikimedia answers with 503 (and sometimes 502/504 or 429) when a server is
-- busy or being restarted. Those are TEMPORARY: the very same request usually
-- succeeds a few seconds later. Until 2.0.72 the first one aborted the whole
-- export, which hit colleagues on long batches.
--
-- Waits between attempts, in seconds. Retry-After from the server wins if it
-- names a longer wait.
local WIEDERHOLBAR = { [429] = true, [500] = true, [502] = true,
                       [503] = true, [504] = true }
local WARTEN = { 3, 8, 20 }
-- A longer Retry-After is capped, not ignored.
local MAX_WARTEN = 120

-- NO pcall anywhere near this: LrTasks.sleep pauses, and a pause cannot cross
-- a C call. Returns true if the caller should try again.
local function nochmalVersuchen(status, headers, versuch)
	if not WIEDERHOLBAR[tonumber(status) or 0] then return false end
	if versuch > #WARTEN then return false end
	local warten = WARTEN[versuch]
	-- Retry-After as a number of seconds; a date is ignored and our own
	-- waiting time applies.
	if type(headers) == 'table' then
		for _, h in ipairs(headers) do
			if type(h) == 'table' and type(h.field) == 'string'
			   and h.field:lower() == 'retry-after' then
				local sek = tonumber(tostring(h.value or ''):match('^%s*(%d+)%s*$'))
				if sek and sek > warten then warten = math.min(sek, MAX_WARTEN) end
			end
		end
	end
	MediaWikiUtils.trace('HTTP ' .. tostring(status) .. ' - the server is busy; '
		.. 'waiting ' .. warten .. ' s, then attempt ' .. (versuch + 1))
	LrTasks.sleep(warten)
	return true
end

-- beforeRetry (optional): called before every repetition, returns the
-- arguments to send instead. For writes that must not simply be sent twice:
-- a 5xx can arrive although the server HAS stored the edit.
function MediaWikiApi.performHttpRequest(path, arguments, requestHeaders, post, beforeRetry)
	local requestBody = MediaWikiApi.createRequestBody(arguments)

	MediaWikiUtils.trace('Performing HTTP request');
	MediaWikiUtils.trace('Path:')
	MediaWikiUtils.trace(path)
	MediaWikiUtils.trace('Request body (credentials/tokens redacted):');
	MediaWikiUtils.trace(redactedArguments(arguments));

	local resultBody, resultHeaders
	local versuch = 0
	repeat
		versuch = versuch + 1
		if versuch > 1 and beforeRetry then
			requestBody = MediaWikiApi.createRequestBody(beforeRetry())
		end
		if post then
			resultBody, resultHeaders = LrHttp.post(path, requestBody, requestHeaders)
		else
			resultBody, resultHeaders = LrHttp.get(path .. '?' .. requestBody, requestHeaders)
		end
		MediaWikiUtils.trace('Result status:');
		MediaWikiUtils.trace(resultHeaders and resultHeaders.status);
	until not (resultHeaders and nochmalVersuchen(resultHeaders.status, resultHeaders, versuch))

	if not resultHeaders or not resultHeaders.status then
		LrErrors.throwUserError(LOC("$$$/LrMediaWiki/Api/NoConnection=No network connection."))
	elseif resultHeaders.status ~= 200 then
		MediaWikiApi.httpError(resultHeaders.status)
	end

	MediaWikiUtils.trace('Result body (tokens redacted):');
	MediaWikiUtils.trace(redactedResponse(resultBody));

	return resultBody
end

-- Actions that change a page. They carry assert=user: if the login is gone,
-- the wiki refuses (assertuserfailed) instead of saving the edit under the
-- IP address - an anonymous session gets a valid CSRF token, too.
local WRITE_ACTIONS = {
	edit = true,
	upload = true,
	wbeditentity = true,
	wbsetlabel = true,
	wbcreateclaim = true,
}

function MediaWikiApi.performRequest(arguments, beforeRetry)
	arguments.format = 'xml'
	if WRITE_ACTIONS[arguments.action] then
		arguments.assert = 'user'
	end
	local requestHeaders = {
		{
			field = 'User-Agent',
			value = MediaWikiApi.userAgent,
		},
		{
			field = 'Content-Type',
			value = 'application/x-www-form-urlencoded',
		},
	}
	MediaWikiApi.addAuthHeader(requestHeaders)

	local resultBody = MediaWikiApi.performHttpRequest(MediaWikiApi.apiPath, arguments, requestHeaders, true, beforeRetry)
	local resultXml = MediaWikiApi.parseXmlDom(LrXml.parseXml(resultBody))
	if resultXml.error then
		-- On CSRF token error: clear cached token and retry once with a fresh token
		if resultXml.error.code == 'badtoken' or resultXml.error.code == 'invalid-csrf-token' then
			MediaWikiUtils.trace('CSRF token invalid, fetching fresh token and retrying...')
			MediaWikiApi.cachedEditToken = nil
			if arguments.token then
				arguments.token = MediaWikiApi.getEditToken()
			end
			resultBody = MediaWikiApi.performHttpRequest(MediaWikiApi.apiPath, arguments, requestHeaders, true, beforeRetry)
			resultXml = MediaWikiApi.parseXmlDom(LrXml.parseXml(resultBody))
			if resultXml.error then
				MediaWikiApi.mediaWikiError(resultXml.error.code, resultXml.error.info)
			end
		else
			MediaWikiApi.mediaWikiError(resultXml.error.code, resultXml.error.info)
		end
	end
	return resultXml
end

function MediaWikiApi.getCurrentPluginVersion()
	local requestHeaders = {
		{
			field = 'User-Agent',
			value = MediaWikiApi.userAgent,
		},
	}
	local resultBody = MediaWikiApi.performHttpRequest(MediaWikiApi.githubApiVersion, {}, requestHeaders, false)
	local resultJson = JSON:decode(resultBody)
	local firstKey = MediaWikiUtils.getFirstKey(resultJson)
	if firstKey ~= nil then
		return resultJson[firstKey].tag_name
	end
	return nil
end

function MediaWikiApi.login(username, password)
-- See https://www.mediawiki.org/wiki/API:Login
	-- Check if the credentials are a main-account or a bot-account.
	-- The different credentials need different login arguments.
	-- The existance of the character "@" inside of an username is an
	-- identicator if the credentials are a bot-account or a main-account.
	local credentials
	if string.find(username, '@') then
		credentials = 'bot-account'
	else
		credentials = 'main-account'
	end
	local msg = 'Credentials: ' .. credentials
	MediaWikiUtils.trace(msg)

	-- A login token needs to be retrieved prior of a login action:
	local arguments = {
		action = 'query',
		meta = 'tokens',
		type = 'login',
		format = 'xml',
	}
	local xml = MediaWikiApi.performRequest(arguments)
	local logintoken = xml.query.tokens.logintoken

	MediaWikiUtils.trace('logintoken received (redacted)')

	-- Perform login:
	if credentials == 'main-account' then
		arguments = {
			action = 'clientlogin',
			loginreturnurl = 'https://www.mediawiki.org', -- dummy; required parameter
			username = username,
			password = password,
			logintoken = logintoken,
		}
		xml = MediaWikiApi.performRequest(arguments)
		local loginResult = xml.clientlogin.status
		if loginResult == 'PASS' then
			return true
		else
			return xml.clientlogin.message
		end
	else -- credentials == bot-account
		assert(credentials == 'bot-account')
		-- Check if a user is logged in:
		arguments = {
			action = 'query',
			meta = 'userinfo',
			format = 'xml',
		}
		xml = MediaWikiApi.performRequest(arguments)
		local id = xml.query.userinfo.id
		local name = xml.query.userinfo.name
		if id == '0' then -- not logged in, name is the IP address
			MediaWikiUtils.trace('Not logged in, need to login')
		else -- id ~= '0' – logged in
			msg = 'Logged in as user \"' .. name .. '\" (ID: ' .. id .. ')'
			MediaWikiUtils.trace(msg)
			if name == username then -- user is already logged in
				MediaWikiUtils.trace('No new login needed (1)')
				return true
			else -- name ~= username
				-- Check if name is main-account name of bot-username
				local pattern = '(.*)@' -- all characters up to "@"
				if name == string.match(username, pattern) then
					MediaWikiUtils.trace('No new login needed (2)')
					return true
				end
				msg = 'Logout and new login needed with username \"' .. username .. '\".'
				MediaWikiUtils.trace(msg)
			end
		end

		arguments = {
			action = 'login',
			lgname = username,
			lgpassword = password,
			lgtoken = logintoken,
		}
		msg = 'Bot-Login needed with username \"' .. username .. '\".'
		MediaWikiUtils.trace(msg)
		xml = MediaWikiApi.performRequest(arguments)
		local loginResult = xml.login.result
		if loginResult == 'Success' then
			return true
		else
			return xml.login.reason
		end
	end
end

-- Returns the name of the user the current session (cookie or bearer token)
-- belongs to, or nil if the request is anonymous. Used to confirm an OAuth
-- login and to show the account name in the export dialog.
-- Asks the wiki who the current bearer token belongs to.
-- Returns the user name, or nil if the token is not accepted (anonymous).
--
-- NO pcall AROUND THE REQUEST. performRequest performs HTTP and therefore
-- pauses; in Lua 5.1 a pause cannot cross a C function, and pcall is one.
-- Until 2.0.65 the request sat in a pcall, which silently turned EVERY
-- failure into nil - the caller then reported "login no longer valid" no
-- matter what had really gone wrong. Network and API errors now travel up
-- as the user errors they are; callers that must not throw use
-- getLoggedInUserSafe below.
function MediaWikiApi.getLoggedInUser()
	local arguments = {
		action = 'query',
		meta = 'userinfo',
		format = 'xml',
	}
	local xml = MediaWikiApi.performRequest(arguments)
	if type(xml) ~= 'table' or not (xml.query and xml.query.userinfo) then
		MediaWikiUtils.trace('userinfo: unexpected response shape')
		return nil
	end
	local id = xml.query.userinfo.id
	if id == nil or id == '0' then -- '0' = anonymous, name is the IP address
		MediaWikiUtils.trace('userinfo: anonymous (id ' .. tostring(id)
			.. ') - the access token was not accepted')
		return nil
	end
	MediaWikiUtils.trace('userinfo: logged in as "'
		.. tostring(xml.query.userinfo.name) .. '"')
	return xml.query.userinfo.name
end

-- Same question, for places that only want to LABEL something and must not
-- throw (the login button, the export dialog opening). Returns
-- user, errorMessage.
--
-- LrTasks.pcall, not pcall: it is the only variant that lets a pausing call
-- inside it. Should it still fail, the reason is at least logged instead of
-- vanishing.
function MediaWikiApi.getLoggedInUserSafe()
	local ok, user = LrTasks.pcall(MediaWikiApi.getLoggedInUser)
	if not ok then
		MediaWikiUtils.trace('userinfo failed: ' .. tostring(user))
		return nil, tostring(user)
	end
	return user
end

function MediaWikiApi.logout()
-- See https://www.mediawiki.org/wiki/API:Logout
	local arguments = {
		action = 'query',
		meta = 'tokens',
		type = 'login',
		format = 'xml',
	}
	local xml = MediaWikiApi.performRequest(arguments)
	local logintoken = xml.query.tokens.logintoken
	MediaWikiUtils.trace('logintoken received (redacted)')
	arguments = {
		action = 'logout',
		token = logintoken,
		-- format = 'xml',
	}
	MediaWikiApi.performRequest(arguments)
end

function MediaWikiApi.getEditToken()
-- See https://www.mediawiki.org/wiki/API:Tokens
-- Token is cached after first retrieval to reduce API requests
	if MediaWikiApi.cachedEditToken then
		return MediaWikiApi.cachedEditToken
	end
	local arguments = {
		action = 'query',
		meta = 'tokens',
		type = 'csrf'; -- default, see https://www.mediawiki.org/wiki/API:Tokens
		format = 'xml',
	}
	local xml = MediaWikiApi.performRequest(arguments)
	MediaWikiApi.cachedEditToken = xml.query.tokens.csrftoken
	return MediaWikiApi.cachedEditToken
end

function MediaWikiApi.clearEditToken()
-- Call this if a request fails with a token error, to force a fresh token
	MediaWikiApi.cachedEditToken = nil
end

-- Reads the wikitext of a page through THE API, not through index.php.
--
-- Until 2.0.68 this used index.php?action=raw and sent the OAuth bearer
-- token along with it. Wikimedia only evaluates bearer tokens on api.php
-- and rest.php; on index.php the Authorization header makes the request
-- fail with HTTP 400 - which the caller then read as "some error", so an
-- existing gallery was never updated and a missing one never created.
--
-- Returns: content, kind, detail, revid
--   revid     id of the revision that was read (only with kind 'ok'); callers
--             pass it as baserevid so that a later write cannot silently
--             overwrite an edit made in between.
--   'ok'      content holds the wikitext (may be an empty string)
--   'missing' the page does not exist yet - the caller may create it
--   'invalid' MediaWiki rejects the title; detail carries the reason
--   'error'   anything else; detail carries a short description
-- JSON reader (formatversion=2). The XML reader below depends on how the
-- Lightroom XML parser hands out text nodes; a page that read back EMPTY
-- (and was then overwritten by the new gallery entries alone) was reported
-- from the field, so JSON is tried first. Same return values as the XML
-- reader; any unexpected shape returns 'error' (the caller then falls back
-- to the XML reader and, failing that, does not write).
function MediaWikiApi.getPageContentJson(page)
	local requestHeaders = {
		{ field = 'User-Agent', value = MediaWikiApi.userAgent },
		{ field = 'Content-Type', value = 'application/x-www-form-urlencoded' },
	}
	MediaWikiApi.addAuthHeader(requestHeaders)
	local body = MediaWikiApi.performHttpRequest(MediaWikiApi.apiPath, {
		action = 'query',
		prop = 'revisions',
		rvprop = 'content|ids',
		rvslots = 'main',
		titles = page,
		format = 'json',
		formatversion = '2',
	}, requestHeaders, true)
	local okDecode, data = pcall(function() return JSON:decode(body) end)
	if not okDecode or type(data) ~= 'table' then
		return nil, 'error', 'JSON not readable'
	end
	if type(data.error) == 'table' then
		return nil, 'error', tostring(data.error.code or 'api error')
	end
	local pages = data.query and data.query.pages
	local pageNode = type(pages) == 'table' and pages[1]
	if type(pageNode) ~= 'table' then
		return nil, 'error', 'unexpected JSON response'
	end
	if pageNode.invalid then
		return nil, 'invalid', pageNode.invalidreason or ''
	end
	if pageNode.missing then
		return nil, 'missing'
	end
	local rev = type(pageNode.revisions) == 'table' and pageNode.revisions[1]
	local slot = type(rev) == 'table' and type(rev.slots) == 'table' and rev.slots.main
	local text = type(slot) == 'table' and slot.content
	if type(text) ~= 'string' or rev.revid == nil then
		return nil, 'error', 'no content in JSON response'
	end
	return text, 'ok', nil, rev.revid
end

function MediaWikiApi.getPageContentXml(page)
	local xml = MediaWikiApi.performRequest {
		action = 'query',
		prop = 'revisions',
		rvprop = 'content|ids',
		rvslots = 'main',
		titles = page,
		format = 'xml',
	}
	local pageNode = xml and xml.query and xml.query.pages and xml.query.pages.page
	if type(pageNode) ~= 'table' then
		return nil, 'error', 'unexpected response'
	end
	-- Attributes without a value arrive as an empty string, so test for nil.
	if pageNode.invalid ~= nil then
		return nil, 'invalid', pageNode.invalidreason or ''
	end
	if pageNode.missing ~= nil then
		return nil, 'missing'
	end
	local rev = pageNode.revisions and pageNode.revisions.rev
	local slot = rev and rev.slots and rev.slots.slot
	local text = slot and slot['*']
	if text == nil and rev ~= nil then
		text = rev['*'] -- wikis without slot support
	end
	if type(text) ~= 'string' then
		if rev ~= nil then
			-- The page exists but is empty: the XML reader only stores text
			-- when there IS text, so an empty page arrives without the key.
			return '', 'ok', nil, rev.revid
		end
		return nil, 'error', 'no content in response'
	end
	return text, 'ok', nil, rev and rev.revid
end

-- JSON first, XML as fallback; see getPageContentJson.
function MediaWikiApi.getPageContent(page)
	local content, kind, detail, revid = MediaWikiApi.getPageContentJson(page)
	if kind ~= 'error' then
		return content, kind, detail, revid
	end
	MediaWikiUtils.trace('JSON page read failed (' .. tostring(detail) .. '), trying XML')
	return MediaWikiApi.getPageContentXml(page)
end

-- Same, for callers that must not abort on a network error. LrTasks.pcall,
-- never plain pcall: the request pauses, and a pause cannot cross a C call.
function MediaWikiApi.getPageContentSafe(page)
	local ok, content, kind, detail, revid = LrTasks.pcall(
		MediaWikiApi.getPageContent, page)
	if not ok then
		return nil, 'error', tostring(content)
	end
	return content, kind, detail, revid
end

function MediaWikiApi.appendToPage(page, section, text, comment)
	local arguments = {
		action = 'edit',
		title = page,
		section = 'new',
		sectiontitle = section,
		text = text,
		summary = comment,
		token = MediaWikiApi.getEditToken(),
	}
	MediaWikiApi.performRequest(arguments)
end

-- options (all optional), the guards against overwriting a page by accident:
--   createonly = true   fail if the page already exists
--   nocreate   = true   fail if the page does not exist
--   baserevid  = id     revision the new text is based on; an edit made in
--                       between is merged by MediaWiki or reported as a
--                       conflict, never silently overwritten
function MediaWikiApi.setPageContent(page, text, comment, options)
	local arguments = {
		action = 'edit',
		title = page,
		text = text,
		summary = comment,
		token = MediaWikiApi.getEditToken(),
	}
	if type(options) == 'table' then
		if options.createonly then arguments.createonly = '1' end
		if options.nocreate then arguments.nocreate = '1' end
		if options.baserevid then arguments.baserevid = tostring(options.baserevid) end
	end
	MediaWikiApi.performRequest(arguments)
end

-- Returns exists, invalidReason. A title the wiki does not accept has no page:
-- exists is false and invalidReason says why.
function MediaWikiApi.existsFile(fileName)
	local arguments = {
		action = 'query',
		titles = 'File:' .. fileName,
	}
	local xml = MediaWikiApi.performRequest(arguments)
	local page = xml.query and xml.query.pages and xml.query.pages.page
	if type(page) == 'table' and page.invalid ~= nil then
		return false, page.invalidreason or ''
	end
	return page and not page.missing
end

function MediaWikiApi.getPageID(fileName)
	local arguments = {
		action = 'query',
		titles = 'File:' .. fileName,
	}
	local xml = MediaWikiApi.performRequest(arguments)
	return xml.query.pages.page.pageid
end

-- Which item statements does the file already carry? Pure: takes the decoded
-- answer of wbgetentities and returns a set { ['P180|Q42'] = true }, or nil
-- if the answer has an unexpected shape.
function MediaWikiApi.existingItemClaims(data, entityId)
	local entity = type(data) == 'table' and type(data.entities) == 'table'
		and data.entities[entityId]
	if type(entity) ~= 'table' then return nil end
	local found = {}
	-- MediaInfo entities say "statements", items say "claims". A file without
	-- structured data has neither (or an empty list).
	local statements = entity.statements or entity.claims
	if type(statements) ~= 'table' then return found end
	for property, list in pairs(statements) do
		if type(list) == 'table' then
			for _, st in ipairs(list) do
				local snak = type(st) == 'table' and st.mainsnak
				local dv = type(snak) == 'table' and snak.datavalue
				local value = type(dv) == 'table' and dv.value
				if type(value) == 'table' and value.id then
					found[tostring(property) .. '|' .. tostring(value.id)] = true
				end
			end
		end
	end
	return found
end

-- PAUSING. Reads the statements of a file; throws if they cannot be read,
-- because writing blindly would add every statement a second time.
function MediaWikiApi.getExistingItemClaims(pageID)
	local requestHeaders = {
		{ field = 'User-Agent', value = MediaWikiApi.userAgent },
		{ field = 'Content-Type', value = 'application/x-www-form-urlencoded' },
	}
	MediaWikiApi.addAuthHeader(requestHeaders)
	local entityId = 'M' .. tostring(pageID)
	local body = MediaWikiApi.performHttpRequest(MediaWikiApi.apiPath, {
		action = 'wbgetentities',
		ids = entityId,
		format = 'json',
		formatversion = '2',
	}, requestHeaders, true)
	local okDecode, data = pcall(function() return JSON:decode(body) end)
	local found = okDecode and MediaWikiApi.existingItemClaims(data, entityId) or nil
	if not found then
		local err = okDecode and type(data) == 'table' and data.error
		MediaWikiApi.mediaWikiError(type(err) == 'table' and err.code or 'wbgetentities',
			type(err) == 'table' and err.info or 'unexpected response')
	end
	return found
end

-- fileExisted: the file was on the wiki before this export. Statements it
-- already has are then left out - wbeditentity ADDS every statement that
-- comes without an id, so each update used to duplicate them.
function MediaWikiApi.wbEditEntity(pageID, labelsTable, claimsTable, fileExisted)
	-- Set all labels and claims in a single API call
	-- labelsTable: { en = "...", de = "...", ... }
	-- claimsTable: list of { property = "P170", value = "Q640" }
	--
	-- The data JSON is built with JSON:encode (never by string concatenation),
	-- so quotes, backslashes and control characters in caption values are
	-- escaped correctly and cannot break or inject into the JSON structure.
	local labels = {}
	for lang, val in pairs(labelsTable) do
		labels[lang] = { language = lang, value = val }
	end

	local claims = {}
	local seen = {}
	for _, claim in ipairs(claimsTable) do
		-- Normalize the value: trim surrounding whitespace and upper-case a
		-- leading "q" (q640 -> Q640). Only emit a claim whose value is then a
		-- single, well-formed QID (Q + digits); a malformed or empty value is
		-- skipped instead of breaking the whole request.
		local canonical = ''
		if claim.value then
			canonical = claim.value:gsub('^%s*(.-)%s*$', '%1')
			canonical = canonical:gsub('^[qQ](%d+)$', 'Q%1')
		end
		local numericId = tonumber(canonical:match('^Q(%d+)$'))
		local claimKey = tostring(claim.property) .. '|' .. canonical
		if numericId and not seen[claimKey] then
			seen[claimKey] = true
			claims[#claims + 1] = {
				mainsnak = {
					snaktype = 'value',
					property = claim.property,
					datavalue = {
						type = 'wikibase-entityid',
						value = {
							['entity-type'] = 'item',
							['numeric-id'] = numericId,
							id = canonical,
						},
					},
				},
				type = 'statement',
				rank = claim.rank or 'normal',
			}
		end
	end

	-- Only include non-empty parts: JSON:encode would serialize an empty Lua
	-- table as [] (array), but the API expects "labels" to be an object.
	-- known = statements the file already has (nil = none to consider).
	-- Returns nil if nothing is left to send.
	local function buildData(known)
		local dataTable = {}
		if next(labels) ~= nil then
			dataTable.labels = labels
		end
		local missing = {}
		for _, claim in ipairs(claims) do
			local key = tostring(claim.mainsnak.property) .. '|' .. claim.mainsnak.datavalue.value.id
			if not (known and known[key]) then
				missing[#missing + 1] = claim
			end
		end
		if #missing > 0 then
			dataTable.claims = missing
		end
		if next(dataTable) == nil then
			return nil
		end
		return JSON:encode(dataTable)
	end

	local known = nil
	if fileExisted and #claims > 0 then
		known = MediaWikiApi.getExistingItemClaims(pageID)
	end
	local dataJson = buildData(known)
	if not dataJson then
		return nil -- nothing (left) to send; treat as no-op
	end

	local arguments = {
		action = 'wbeditentity',
		id = 'M' .. pageID,
		data = dataJson,
		token = MediaWikiApi.getEditToken(),
		format = 'xml',
	}
	-- After a 5xx the edit may already be stored: look before sending again.
	local function withoutKnownClaims()
		if #claims > 0 then
			arguments.data = buildData(MediaWikiApi.getExistingItemClaims(pageID)) or '{}'
		end
		return arguments
	end
	local xml = MediaWikiApi.performRequest(arguments, withoutKnownClaims)
	return xml
end

function MediaWikiApi.wbSetLabel(pageID, caption, language)
	local arguments = {
		action = 'wbsetlabel',
		id = 'M' .. pageID,
		language = language or 'en',
		value = caption,
		token = MediaWikiApi.getEditToken(),
	}
	local xml = MediaWikiApi.performRequest(arguments)
	return xml
end

function MediaWikiApi.wbCreateClaim(pageID, property, value)
	-- value should be a Q-item ID like "Q640"
	-- Wikibase API requires value as JSON: {"entity-type":"item","id":"Q640"}
	local jsonValue
	if string.match(value, '^Q%d+$') then
		jsonValue = '{"entity-type":"item","id":"' .. value .. '"}'
	else
		jsonValue = value -- pass through as-is for other value types
	end
	local arguments = {
		action = 'wbcreateclaim',
		entity = 'M' .. pageID,
		snaktype = 'value',
		property = property,
		value = jsonValue,
		token = MediaWikiApi.getEditToken(),
		format = 'xml',
	}
	local xml = MediaWikiApi.performRequest(arguments)
	return xml
end

function MediaWikiApi.upload(fileName, sourceFilePath, text, comment, ignoreWarnings)
	local sourceFileName = LrPathUtils.leafName(sourceFilePath)

	local requestHeaders = {
		{
			field = 'User-Agent',
			value = MediaWikiApi.userAgent,
		},
	}
	MediaWikiApi.addAuthHeader(requestHeaders)

	-- The multipart upload does not go through performRequest, so it needs its
	-- own one-time retry on a stale CSRF token (long batches can outlive it).
	local resultXml
	local repeated = false -- was the file sent again after a 5xx?
	for attempt = 1, 2 do
		local arguments = {
			action = 'upload',
			filename = fileName,
			text = text,
			comment = comment,
			token = MediaWikiApi.getEditToken(),
			assert = 'user', -- see WRITE_ACTIONS
			format = 'xml',
		}
		if ignoreWarnings then
			arguments.ignorewarnings = 'true'
		end
		local requestBody = {}
		for key, value in pairs(arguments) do
			requestBody[#requestBody + 1] = {
				name = key,
				value = value,
			}
		end
		requestBody[#requestBody + 1] = {
			name = 'file',
			fileName = sourceFileName,
			filePath = sourceFilePath,
			contentType = 'application/octet-stream',
		}

		-- Same repetition as for ordinary requests. The server may have stored
		-- the file and still answered 5xx; the repetition then reports that it
		-- exists. Whether that means success is decided further down.
		local resultBody, resultHeaders
		local netzVersuch = 0
		repeat
			netzVersuch = netzVersuch + 1
			resultBody, resultHeaders = LrHttp.postMultipart(
				MediaWikiApi.apiPath, requestBody, requestHeaders)
			MediaWikiUtils.trace('Upload result status:')
			MediaWikiUtils.trace(resultHeaders and resultHeaders.status)
		until not (resultHeaders
			and nochmalVersuchen(resultHeaders.status, resultHeaders, netzVersuch))
		if netzVersuch > 1 then repeated = true end

		if not resultHeaders or not resultHeaders.status then
			LrErrors.throwUserError(LOC("$$$/LrMediaWiki/Api/NoConnection=No network connection."))
		elseif resultHeaders.status ~= 200 then
			MediaWikiApi.httpError(resultHeaders.status)
		end

		resultXml = MediaWikiApi.parseXmlDom(LrXml.parseXml(resultBody))
		if resultXml.error then
			local code = resultXml.error.code
			if attempt == 1 and (code == 'badtoken' or code == 'invalid-csrf-token') then
				MediaWikiUtils.trace('Upload: CSRF token invalid, fetching fresh token and retrying...')
				MediaWikiApi.clearEditToken()
			elseif repeated and code == 'fileexists-no-change' then
				MediaWikiUtils.trace('Upload: the first attempt had been stored despite the 5xx')
				return true
			else
				MediaWikiApi.mediaWikiError(resultXml.error.code, resultXml.error.info)
			end
		else
			break -- success (or warning), leave the retry loop
		end
	end

	local uploadResult = resultXml.upload.result
	if uploadResult == 'Success' then
		return true
	elseif uploadResult == 'Warning' then
		-- The caller checked right before that this name was free (without
		-- ignoreWarnings only new files get here), so after a repetition
		-- "exists" can only be our own first attempt.
		if repeated and not ignoreWarnings and type(resultXml.upload.warnings) == 'table'
			and resultXml.upload.warnings.exists ~= nil then
			MediaWikiUtils.trace('Upload: the first attempt had been stored despite the 5xx')
			return true
		end
		local warnings = ''
		-- concatenate the keys of the warnings table (= MediaWiki name of the warning)
		for warning in pairs(resultXml.upload.warnings) do
			if warnings ~= '' then
				warnings = warnings .. ', '
			end
			warnings = warnings .. warning
		end
		return warnings
	else
		return uploadResult
	end
end

return MediaWikiApi
