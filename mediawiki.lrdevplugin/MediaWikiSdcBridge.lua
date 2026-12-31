-- This file is part of the LrMediaWiki2 project and distributed under the
-- terms of the MIT license (see LICENSE.txt file in the project root
-- directory).
--
-- Lightroom side of the background bridge (see bridge/sdcbridge.go).
--
-- WHAT THIS DOES
--
-- A small local HTTP server serves the editor page under
-- http://127.0.0.1:PORT/. Because the page then has a real origin, it can
-- use fetch and Server-Sent-Events without CORS and without running into
-- the Private-Network block that killed the earlier loopback attempt.
--
-- Lightroom itself never listens. It only calls out, once a second:
--
--	POST /sync  – push the current photo's data (only when the selection
--	              actually changed) and pick up any pending result in the
--	              same response. Doubles as the heartbeat that keeps the
--	              helper alive.
--
-- PAUSING CALLS – the single most important rule in this file. In Lua 5.1
-- a coroutine cannot yield across a C function, and pcall IS a C function.
-- Anything that waits (LrTasks.sleep, LrTasks.execute, LrHttp.get/post,
-- getTargetPhoto, getPropertyForPlugin, withWriteAccessDo) therefore must
-- NOT sit inside a pcall, not even an outer one several levels up. Only
-- non-pausing work (io.*, json, LrPathUtils, LrFileUtils.exists/delete,
-- LrPrefs) is wrapped below.
--
-- UNVERIFIED, flagged deliberately:
--	* the detached launch line, especially the Windows variant – it is
--	  built as a .bat file precisely because quoting through cmd is
--	  fragile. If the helper does not come up, the log file named in
--	  bridgeLogPath() is the first place to look.
--	* whether a process started this way outlives Lightroom. It does not
--	  matter much: the helper shuts itself down once the heartbeats stop.

local LrApplication = import 'LrApplication'
local LrFileUtils = import 'LrFileUtils'
local LrHttp = import 'LrHttp'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'

local MediaWikiUtils = require 'MediaWikiUtils'
local MediaWikiSdcData = require 'MediaWikiSdcData'
local json = require 'JSON'

local MediaWikiSdcBridge = {}

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------

-- How often Lightroom talks to the helper. Also the granularity at which
-- a photo change reaches the open page.
local SYNC_SECONDS = 1

-- The helper shuts itself down after this long without a heartbeat. Must
-- be comfortably longer than SYNC_SECONDS.
local IDLE_TIMEOUT = '3m'

-- How long to wait for the helper to write its port file after launch.
local START_TIMEOUT = 10

-- Budget for every candidate except the last one, so that a build for the
-- wrong architecture is not felt as a hang.
local FAST_TIMEOUT = 3

--------------------------------------------------------------------------------
-- Live state
--------------------------------------------------------------------------------

MediaWikiSdcBridge.running = false   -- is our sync loop active?
MediaWikiSdcBridge.port = nil
MediaWikiSdcBridge.token = nil
MediaWikiSdcBridge.lastError = nil
MediaWikiSdcBridge.subscribers = 0   -- open editor pages, as reported by /sync
MediaWikiSdcBridge.lastSync = nil

--------------------------------------------------------------------------------
-- Paths
--------------------------------------------------------------------------------

local function tempDir()
	local dir
	pcall(function() dir = LrPathUtils.getStandardFilePath('temp') end)
	if not dir then
		pcall(function() dir = LrPathUtils.getStandardFilePath('desktop') end)
	end
	return dir
end

-- Ein Wert, der sicher in eine Unix-Shell-Zeile passt. Einfache
-- Anfuehrungszeichen schuetzen alles ausser dem einfachen Anfuehrungszeichen
-- selbst; das wird ausgeschlossen, ein escaptes angehaengt und wieder
-- geoeffnet ('\''). Keine Zeichenkette aus einem Pfad geht ungequotet in
-- LrTasks.execute - Pfade kommen aus Nutzerordnern und duerfen $, `, Leer-
-- und Sonderzeichen enthalten.
--
-- Steht bewusst GANZ OBEN: ein `local function` ist erst ab seiner
-- Definitionszeile sichtbar, ein Aufruf darueber waere ein stiller
-- nil-Griff (Pruefstufe 4c wacht darueber).
local function shellQuote(s)
	local text = tostring(s or '')
	local escaped = text:gsub("'", "'\\''")
	return "'" .. escaped .. "'"
end

-- Architektur des Macs, einmal ermittelt und gemerkt.
--
-- Es gibt keinen dokumentierten SDK-Aufruf dafuer, also `uname -m`. Das
-- PAUSIERT (LrTasks.execute) und darf deshalb nicht in einem pcall stehen -
-- start() ist ohnehin pausierend, dort ist es richtig aufgehoben.
local macArch = nil
local function detectMacArch()
	if macArch ~= nil then return macArch end
	local out = LrPathUtils.child(tempDir(), 'lrmediawiki2-sdc-arch.txt')
	LrTasks.execute('/usr/bin/uname -m > ' .. shellQuote(out) .. ' 2>/dev/null')
	-- Bewusst mit io.* statt mit readFile(): readFile wird weiter unten in
	-- dieser Datei definiert und waere hier oben noch nicht sichtbar. Ein
	-- `local function` gilt erst ab seiner Definition - der Aufruf waere ein
	-- Griff nach einer globalen Variablen und damit ein Laufzeitabbruch, den
	-- `luac -p` nicht findet. io.* pausiert nicht.
	local text = nil
	pcall(function()
		local fh = io.open(out, 'r')
		if fh then text = fh:read('*a'); fh:close() end
	end)
	pcall(function() LrFileUtils.delete(out) end)
	macArch = type(text) == 'string' and (text:match('([%w_]+)') or '') or ''
	MediaWikiUtils.trace('SDC bridge: uname -m -> "' .. tostring(macArch) .. '"')
	return macArch
end

-- Jede mitgelieferte Programmdatei, die es wirklich gibt, in der Reihenfolge,
-- in der sie versucht werden soll.
--
-- Bis 2.0.42 wurden auf dem Mac BEIDE Scheiben hintereinander gestartet, weil
-- die Architektur nicht erkannt wurde. Das ist Unsinn: eine Fassung fuer die
-- falsche Architektur kann nicht laufen, und der Fehlversuch kostet nur Zeit.
-- Jetzt entscheidet `uname -m`, und wenn `baue-bruecke.sh` mit lipo eine
-- universelle Fassung erzeugt hat, gibt es ohnehin nur eine Datei.
--
-- PAUSIEREND auf dem Mac (wegen detectMacArch) - nicht in einem pcall aufrufen.
local function binaryCandidates()
	local binDir = LrPathUtils.child(_PLUGIN.path, 'bin')
	local names
	if WIN_ENV == true then
		names = { 'sdcbridge-win-amd64.exe' }
	else
		names = MediaWikiSdcData.macOrder(detectMacArch())
	end
	local found = {}
	for _, name in ipairs(names) do
		local p = LrPathUtils.child(binDir, name)
		if LrFileUtils.exists(p) then found[#found + 1] = p end
	end
	return found
end

local function portFilePath()
	return LrPathUtils.child(tempDir(), 'lrmediawiki2-sdc-bridge-port.json')
end

local function pagePath()
	return LrPathUtils.child(tempDir(), 'lrmediawiki2-sdc-editor.html')
end

function MediaWikiSdcBridge.bridgeLogPath()
	return LrPathUtils.child(tempDir(), 'lrmediawiki2-sdc-bridge.log')
end

--------------------------------------------------------------------------------
-- Small non-pausing helpers
--------------------------------------------------------------------------------

local function readFile(path)
	local content
	local ok = pcall(function()
		local fh = assert(io.open(path, 'r'))
		content = fh:read('*a')
		fh:close()
	end)
	if ok then return content end
	return nil
end

local function writeFile(path, text)
	local ok, err = pcall(function()
		local fh = assert(io.open(path, 'w'))
		fh:write(text)
		fh:close()
	end)
	return ok, err
end

local function decode(text)
	if type(text) ~= 'string' or text == '' then return nil end
	local ok, value = pcall(function() return json:decode(text) end)
	if ok and type(value) == 'table' then return value end
	return nil
end

local function encode(value)
	local ok, text = pcall(function() return json:encode(value) end)
	if ok and type(text) == 'string' then return text end
	return nil
end

function MediaWikiSdcBridge.baseUrl()
	if not MediaWikiSdcBridge.port then return nil end
	return 'http://127.0.0.1:' .. tostring(MediaWikiSdcBridge.port)
end

-- The URL to open in the browser.
function MediaWikiSdcBridge.editorUrl()
	local base = MediaWikiSdcBridge.baseUrl()
	if not base or not MediaWikiSdcBridge.token then return nil end
	return base .. '/?t=' .. MediaWikiSdcBridge.token
end

--------------------------------------------------------------------------------
-- Writing the editor page
--------------------------------------------------------------------------------

-- The helper reads the page from disk on every request, so the page only
-- has to be written once per session – and a change to the template shows
-- up after a browser reload without rebuilding anything.
--
-- Note that NO payload is injected here: in bridge mode the page fetches
-- its data from /state. The sample payload baked into the template stays,
-- which is what makes the file still usable when opened on its own.
local function writeEditorPage()
	local okTemplate, templateMod = pcall(function() return require 'SdcEditorTemplate' end)
	if not okTemplate or type(templateMod) ~= 'table' or type(templateMod.html) ~= 'string' then
		return nil, LOC("$$$/LrMediaWiki/Editor/PageMissing=The editor page (SdcEditorTemplate.lua) is missing or cannot be loaded.")
	end
	local path = pagePath()
	local ok, err = writeFile(path, templateMod.html)
	if not ok then
		return nil, LOC("$$$/LrMediaWiki/Editor/PageNotWritten=The editor page could not be written: ^1", tostring(err))
	end
	return path
end

--------------------------------------------------------------------------------
-- Talking to the helper – PAUSING
--------------------------------------------------------------------------------

local function httpJson(url, body)
	local headers = {
		{ field = 'Content-Type', value = 'application/json' },
		{ field = 'User-Agent', value = 'LrMediaWiki2-bridge' },
	}
	-- NOT inside a pcall: LrHttp pauses.
	local resultBody, resultHeaders = LrHttp.post(url, body or '{}', headers)
	local status = resultHeaders and resultHeaders.status or nil
	return resultBody, status
end

-- Is a helper answering on this port? Uses /health, which needs no token.
local function probe(port)
	-- ACHTUNG, hier lag bis 2.0.37 ein Fehler: LrHttp.get gibt (body, headers)
	-- zurueck, NICHT (body, status). Der zweite Rueckgabewert ist eine Tabelle,
	-- ein Vergleich mit 200 ist deshalb IMMER wahr-ungleich und die Pruefung
	-- schlug immer fehl, obwohl der Server sauber antwortete. Der Status steht
	-- in headers.status - genau so macht es MediaWikiApi.lua seit Jahren.
	local body, headers = LrHttp.get('http://127.0.0.1:' .. tostring(port) .. '/health')
	local status = headers and headers.status or nil
	if status ~= 200 then
		MediaWikiUtils.trace('SDC bridge probe: port ' .. tostring(port)
			.. ' -> status ' .. tostring(status))
		return false
	end
	local data = decode(body)
	if not (type(data) == 'table' and data.app == 'sdcbridge') then
		MediaWikiUtils.trace('SDC bridge probe: port ' .. tostring(port)
			.. ' answered 200, but not with sdcbridge JSON: ' .. tostring(body))
		return false
	end
	return true
end

-- Does the helper on this port accept OUR token? /state needs the token, so
-- anything but 403 means the helper is the one started with it. Guards against
-- pairing the port of one helper with the token of another (see start()).
local function owns(port, token)
	local _, headers = LrHttp.get('http://127.0.0.1:' .. tostring(port)
		.. '/state?t=' .. tostring(token))
	local status = headers and headers.status or nil
	if status == nil or status == 403 then
		MediaWikiUtils.trace('SDC bridge: port ' .. tostring(port)
			.. ' does not accept this session token (status ' .. tostring(status) .. ')')
		return false
	end
	return true
end

--------------------------------------------------------------------------------
-- Starting the helper – PAUSING (LrTasks.execute)
--------------------------------------------------------------------------------

-- Builds the detached launch command. On macOS a trailing "&" is enough.
-- On Windows the command goes through cmd, where quoting an executable
-- path that contains spaces AND passing arguments is notoriously
-- error-prone, so a one-line .bat is written and that is executed instead.
local function launch(bin, token, page, portFile, logFile)
	local args = ' --token=' .. token
		.. ' --page="' .. page .. '"'
		.. ' --portfile="' .. portFile .. '"'
		.. ' --log="' .. logFile .. '"'
		.. ' --idle=' .. IDLE_TIMEOUT

	if WIN_ENV == true then
		local batPath = LrPathUtils.child(tempDir(), 'lrmediawiki2-sdc-bridge-start.bat')
		local bat = '@echo off\r\n'
			.. 'start "" /B "' .. bin .. '"' .. args .. '\r\n'
		local ok, err = writeFile(batPath, bat)
		if not ok then
			return false, LOC("$$$/LrMediaWiki/Bridge/StartFile=The start file could not be written: ^1", tostring(err))
		end
		-- LrTasks.execute pauses – no pcall around it.
		local code = LrTasks.execute('""' .. batPath .. '""')
		return true, nil, code
	end

	-- Unix: EINFACHE Anfuehrungszeichen, und ein enthaltenes ' wird
	-- ausgeschlossen und wieder angehaengt ('\''). Mit doppelten
	-- Anfuehrungszeichen wuerde die Shell $ und ` im Pfad auswerten - und
	-- das Zusatzmodul darf in einem Ordner liegen, den der Nutzer benannt
	-- hat. Ein Ordner "Fotos $(whoami)" oder "Haralds Sachen" ist auf dem
	-- Mac erlaubt; beides waere sonst ein offener Weg in die Shell.
	local macArgs = ' --token=' .. shellQuote(token)
		.. ' --page=' .. shellQuote(page)
		.. ' --portfile=' .. shellQuote(portFile)
		.. ' --log=' .. shellQuote(logFile)
		.. ' --idle=' .. IDLE_TIMEOUT
	local cmd = shellQuote(bin) .. macArgs .. ' >/dev/null 2>&1 &'
	local code = LrTasks.execute(cmd)
	return true, nil, code
end

-- Starts the helper if it is not already up. Returns true on success.
-- PAUSING – call from an async task, never inside a pcall.
local function startLocked()
	MediaWikiSdcBridge.lastError = nil

	-- Already up in this session?
	if MediaWikiSdcBridge.port and MediaWikiSdcBridge.token
		and probe(MediaWikiSdcBridge.port) then
		return true
	end

	local dir = tempDir()
	if not dir then
		MediaWikiSdcBridge.lastError = LOC("$$$/LrMediaWiki/Bridge/NoTemp=No temporary folder found.")
		return false
	end

	local candidates = binaryCandidates()
	if #candidates == 0 then
		MediaWikiSdcBridge.lastError = LOC("$$$/LrMediaWiki/Bridge/BinMissing=The background app is missing from the plug-in's \"bin\" folder (^1).", 
			tostring(LrPathUtils.child(_PLUGIN.path, 'bin')))
		return false
	end

	local page, pageErr = writeEditorPage()
	if not page then
		MediaWikiSdcBridge.lastError = pageErr
		return false
	end

	local token = MediaWikiSdcData.makeToken(tostring(page))
	local logFile = MediaWikiSdcBridge.bridgeLogPath()
	local portFile = portFilePath()

	-- Try each shipped build until one reports a port. A build for the wrong
	-- architecture simply never writes the port file, so the loop is also the
	-- architecture check. Only the LAST candidate gets the full timeout; the
	-- earlier ones fail fast so a wrong guess is not felt as a hang.
	local info, lastLaunchErr = nil, nil
	for index, bin in ipairs(candidates) do
		-- A leftover port file from a crashed helper would be read as if a
		-- helper were running, so it goes first – before every attempt.
		if LrFileUtils.exists(portFile) then
			pcall(function() LrFileUtils.delete(portFile) end)
		end

		local launched, launchErr = launch(bin, token, page, portFile, logFile)
		if not launched then
			lastLaunchErr = launchErr
		else
			local budget = (index == #candidates) and START_TIMEOUT or FAST_TIMEOUT
			-- Wait for the port file. LrTasks.sleep pauses – no pcall.
			local waited = 0
			while waited < budget do
				LrTasks.sleep(0.25)
				waited = waited + 0.25
				if LrFileUtils.exists(portFile) then
					local candidateInfo = decode(readFile(portFile))
					if candidateInfo and tonumber(candidateInfo.port) then
						info = candidateInfo
						break
					end
				end
			end
			if info then
				MediaWikiUtils.trace('SDC bridge: started ' .. tostring(bin))
				break
			end
			MediaWikiUtils.trace('SDC bridge: no port file from ' .. tostring(bin))
		end
	end

	if not info and lastLaunchErr then
		MediaWikiSdcBridge.lastError = lastLaunchErr
		return false
	end

	if not info then
		MediaWikiSdcBridge.lastError =
			LOC("$$$/LrMediaWiki/Bridge/NoAnswer=The background app did not respond.^n^nLog: ^1", tostring(logFile))
		MediaWikiUtils.trace('SDC bridge: no port file after ' .. tostring(START_TIMEOUT) .. ' s')
		return false
	end

	if not probe(tonumber(info.port)) then
		MediaWikiSdcBridge.lastError =
			LOC("$$$/LrMediaWiki/Bridge/PortSilent=The background app is running but does not answer on port ^1.", tostring(info.port))
		return false
	end

	-- The helper on that port must be the one started with THIS token.
	if not owns(tonumber(info.port), token) then
		MediaWikiSdcBridge.lastError =
			LOC("$$$/LrMediaWiki/Bridge/WrongToken=The background app on port ^1 does not belong to this session (wrong session token).^n^nPlease restart Lightroom.", tostring(info.port))
		return false
	end

	MediaWikiSdcBridge.port = tonumber(info.port)
	MediaWikiSdcBridge.token = token
	MediaWikiUtils.trace('SDC bridge: up on port ' .. tostring(MediaWikiSdcBridge.port))
	return true
end

-- ONE start at a time. Until 2.1.22 two tasks could start side by side - the
-- autostart from MediaWikiInit and a click on the menu a moment later. Each
-- made its own token and launched its own helper, but both wrote and read the
-- SAME port file: the session then held the port of one helper and the token
-- of the other, and the browser (and Lightroom's own /sync) got "forbidden".
-- A second caller now waits for the first and takes its result.
function MediaWikiSdcBridge.start()
	-- A flag left standing (the starting task was cancelled by Lightroom
	-- before it could lower it) must not block every later start: after
	-- STALE_START seconds it no longer counts.
	local STALE_START = 60
	if MediaWikiSdcBridge.starting
		and os.time() - (MediaWikiSdcBridge.startingSince or 0) > STALE_START then
		MediaWikiUtils.trace('SDC bridge: stale start flag ignored')
		MediaWikiSdcBridge.starting = false
	end
	if MediaWikiSdcBridge.starting then
		local waited = 0
		-- LrTasks.sleep pauses - no pcall. Longest possible start: every
		-- candidate but the last fails fast, the last takes the full timeout.
		while MediaWikiSdcBridge.starting and waited < START_TIMEOUT + 4 * FAST_TIMEOUT + 5 do
			LrTasks.sleep(0.25)
			waited = waited + 0.25
		end
		return MediaWikiSdcBridge.port ~= nil and MediaWikiSdcBridge.token ~= nil
	end
	MediaWikiSdcBridge.starting = true
	MediaWikiSdcBridge.startingSince = os.time()
	-- LrTasks.pcall, not pcall: startLocked pauses. The flag must come down
	-- even if it throws, or no later start would ever run.
	local ok, result = LrTasks.pcall(startLocked)
	MediaWikiSdcBridge.starting = false
	if not ok then
		MediaWikiSdcBridge.lastError = tostring(result)
		MediaWikiUtils.trace('SDC bridge: start failed: ' .. tostring(result))
		return false
	end
	return result
end


--------------------------------------------------------------------------------
-- The sync loop – PAUSING throughout
--------------------------------------------------------------------------------

-- Applies a result that came back from the page. Refuses to write if the
-- photo key no longer matches: between opening the page and pressing save
-- the user may have moved on in Lightroom, and silently writing to the
-- wrong photo would be the worst possible outcome.
local function applyIncoming(catalog, result, currentPhoto, currentKey)
	if type(result) ~= 'table' then return end

	-- Only the event sets changed (saved or deleted in the page): store them
	-- and touch no photo - so no photo-key or selection check is needed.
	if result.setsOnly == true then
		local LrDialogs = import 'LrDialogs'
		if MediaWikiSdcData.storeEventSets(result.eventSets) then
			MediaWikiUtils.trace('SDC bridge: event sets stored')
			LrDialogs.showBezel(LOC "$$$/LrMediaWiki/Bridge/SetsStored=Event sets saved", 1.5)
		end
		return
	end

	local key = MediaWikiSdcData.trim(result.photoKey or '')
	-- No photo active in Lightroom counts as "another photo": the photo seen
	-- last must not receive a result meant for a different one.
	if not currentPhoto or (key ~= '' and key ~= currentKey) then
		MediaWikiUtils.trace('SDC bridge: result for ' .. key
			.. ' but Lightroom is on ' .. currentKey .. ' – not applied')
		local LrDialogs = import 'LrDialogs'
		LrDialogs.message(LOC("$$$/LrMediaWiki/Bridge/Title=LrMediaWiki2 – background app"),
			LOC("$$$/LrMediaWiki/Bridge/OtherPhoto=The result belongs to a different photo than the one selected now. Nothing was changed.^n^nPlease select the right photo and save again."),
			'warning')
		return
	end

	-- Auf die ganze Markierung schreiben? Die Liste wird JETZT frisch geholt,
	-- nicht die aus dem Payload benutzt - und nur uebernommen, wenn sie noch
	-- genauso gross ist wie beim Ankreuzen. getTargetPhotos pausiert.
	local targets = catalog:getTargetPhotos()
	local nowCount = targets and #targets or 1
	local scope = MediaWikiSdcData.applyScope(
		result.applyToAll, result.photoCount, nowCount)

	local LrDialogs = import 'LrDialogs'
	if scope == 'mismatch' then
		MediaWikiUtils.trace('SDC bridge: selection changed ('
			.. tostring(result.photoCount) .. ' -> ' .. tostring(nowCount)
			.. ') – not applied')
		LrDialogs.message(LOC("$$$/LrMediaWiki/Bridge/Title=LrMediaWiki2 – background app"),
			LOC("$$$/LrMediaWiki/Editor/SelectionChanged=^1 photos were selected when the editor was opened, now it is ^2. Nothing was changed.^n^nPlease restore the selection and save again – or clear the box “to all selected photos”.", 
				tostring(result.photoCount), tostring(nowCount)),
			'warning')
		return
	end

	local written = MediaWikiSdcData.applyResult(catalog,
		scope == 'all' and targets or currentPhoto, result)
	MediaWikiUtils.trace('SDC bridge: result applied to '
		.. tostring(written) .. ' photo(s)')

	local text = LOC("$$$/LrMediaWiki/Editor/AppliedOne=SDC applied. ^1", MediaWikiSdcData.describeResult(result))
	if written and written > 1 then
		text = LOC("$$$/LrMediaWiki/Editor/AppliedMany=SDC applied to ^1 photos. ^2", tostring(written), 
			MediaWikiSdcData.describeResult(result))
	end
	LrDialogs.showBezel(text, 2)
end

-- The permanent loop. Runs until MediaWikiSdcBridge.running goes false or a
-- newer loop has been started (generation).
-- PAUSING – must run in its own async task with no plain pcall above it.
function MediaWikiSdcBridge.loop(generation)
	local catalog = LrApplication.activeCatalog()
	local lastKey = ''
	local lastCount = -1
	local currentPhoto = nil
	local failures = 0
	local function active()
		return MediaWikiSdcBridge.running
			and (generation == nil or generation == MediaWikiSdcBridge.generation)
	end

	while active() do
		LrTasks.sleep(SYNC_SECONDS)
		if not active() then break end

		local url = MediaWikiSdcBridge.baseUrl()
		if not url then break end
		url = url .. '/sync?t=' .. MediaWikiSdcBridge.token

		-- Has the selection changed? getTargetPhoto pauses.
		local photo = catalog:getTargetPhoto()
		local key = MediaWikiSdcData.photoKey(photo)

		-- Auch die ANZAHL beobachten: wird die Markierung erweitert, ohne dass
		-- sich das aktive Foto aendert, muss die Seite das erfahren - sonst
		-- steht dort eine veraltete Zahl neben dem Haken.
		local targets = catalog:getTargetPhotos()
		local count = targets and #targets or 1

		local statePart = 'null'
		local pushed = false
		if photo and (key ~= lastKey or count ~= lastCount) then
			-- collectPayload pauses (catalog reads) – no pcall.
			local payload = MediaWikiSdcData.collectPayload(photo, count)
			local text = encode(payload)
			if text then
				statePart = text
				pushed = true
				currentPhoto = photo
				MediaWikiUtils.trace('SDC bridge: pushing ' .. tostring(payload.fileName))
			end
		else
			currentPhoto = photo -- nil if nothing is selected any more
		end

		local body, status = httpJson(url, '{"state":' .. statePart .. '}')

		if status ~= 200 then
			failures = failures + 1
			-- Three misses in a row means the helper is gone (crashed, or
			-- shut itself down). Stop quietly rather than hammering it.
			if failures >= 3 then
				MediaWikiUtils.trace('SDC bridge: helper unreachable, stopping loop')
				MediaWikiSdcBridge.running = false
				MediaWikiSdcBridge.port = nil
				break
			end
		else
			failures = 0
			-- Only now has the page got the photo. Remembered before the
			-- request, a lost one left the page on the previous photo.
			if pushed then
				lastKey = key
				lastCount = count
			end
			MediaWikiSdcBridge.loopErrors = 0
			MediaWikiSdcBridge.lastSync = os.time()
			local data = decode(body)
			if data then
				MediaWikiSdcBridge.subscribers = tonumber(data.subs) or 0
				if data.result ~= nil and type(data.result) == 'table' then
					-- The helper hands a result out only once. If writing it
					-- fails, runLoop tells the user (see there).
					MediaWikiSdcBridge.applying = true
					applyIncoming(catalog, data.result, currentPhoto, key)
					MediaWikiSdcBridge.applying = false
					-- Force a fresh push so the page sees the stored values.
					lastKey = ''
				end
			end
		end
	end

	MediaWikiUtils.trace('SDC bridge: loop ended')
end

-- Keeps the loop alive. Until 2.1.23 any error inside the loop (a busy
-- catalog, say) ended its task while `running` stayed true: the bridge looked
-- active, nothing was synchronised any more, and only a restart of Lightroom
-- helped. Now the loop is started again; after MAX_LOOP_ERRORS errors without
-- a single successful sync in between it gives up AND says so, and the next
-- click on the menu starts it afresh. PAUSING.
local MAX_LOOP_ERRORS = 5
local function runLoop(generation)
	MediaWikiSdcBridge.loopErrors = 0
	while true do
		-- LrTasks.pcall, not pcall: the loop pauses.
		local ok, err = LrTasks.pcall(MediaWikiSdcBridge.loop, generation)
		if ok or generation ~= MediaWikiSdcBridge.generation then return end
		MediaWikiSdcBridge.lastError = tostring(err)
		MediaWikiUtils.trace('SDC bridge: loop failed: ' .. tostring(err))
		if MediaWikiSdcBridge.applying then
			MediaWikiSdcBridge.applying = false
			local LrDialogs = import 'LrDialogs'
			LrDialogs.message(LOC("$$$/LrMediaWiki/Bridge/Title=LrMediaWiki2 – background app"),
				LOC("$$$/LrMediaWiki/Bridge/ApplyFailed=The data from the editor could not be written to the catalog. Please save again in the browser.^n^n^1", tostring(err)),
				'warning')
		end
		MediaWikiSdcBridge.loopErrors = MediaWikiSdcBridge.loopErrors + 1
		if MediaWikiSdcBridge.loopErrors >= MAX_LOOP_ERRORS then
			MediaWikiUtils.trace('SDC bridge: too many errors, loop given up')
			MediaWikiSdcBridge.running = false
			return
		end
		LrTasks.sleep(2)
	end
end

--------------------------------------------------------------------------------
-- Public control
--------------------------------------------------------------------------------

-- Starts helper and loop. PAUSING – call from an async task.
function MediaWikiSdcBridge.ensureRunning()
	if MediaWikiSdcBridge.running and MediaWikiSdcBridge.port then
		return true
	end
	if not MediaWikiSdcBridge.start() then
		return false
	end
	-- A second caller that waited in start() arrives here after the first
	-- has already started the loop - one loop is enough.
	if MediaWikiSdcBridge.running then
		return true
	end
	MediaWikiSdcBridge.running = true
	-- A loop that was stopped a moment ago may still be waiting in its pause;
	-- the new number makes it end instead of running next to this one.
	local generation = (MediaWikiSdcBridge.generation or 0) + 1
	MediaWikiSdcBridge.generation = generation
	LrTasks.startAsyncTask(function()
		runLoop(generation)
	end)
	return true
end

-- Stops the loop. The helper notices the missing heartbeats and shuts
-- itself down; there is no need to kill a process from here.
function MediaWikiSdcBridge.stop()
	MediaWikiSdcBridge.running = false
	MediaWikiSdcBridge.port = nil
	MediaWikiSdcBridge.token = nil
	MediaWikiSdcBridge.subscribers = 0
end

function MediaWikiSdcBridge.isEnabled()
	local p = MediaWikiSdcData.prefs()
	-- Opt-in: nothing is launched behind the user's back on first install.
	return p.sdcBridgeEnabled == true
end

function MediaWikiSdcBridge.setEnabled(value)
	pcall(function() MediaWikiSdcData.prefs().sdcBridgeEnabled = (value == true) end)
end

return MediaWikiSdcBridge
