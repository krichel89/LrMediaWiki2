-- This file is part of the LrMediaWiki2 project and distributed under the
-- terms of the MIT license (see LICENSE.txt file in the project root
-- directory).
--
-- Shared data logic for both routes into the browser-based SDC editor:
-- the background bridge (MediaWikiSdcBridge.lua) and the file fallback
-- (ToolEditSdcWeb.lua). Both used to carry their own copy; they are one
-- module now so that a change to the data model cannot land in only one
-- of them.
--
-- PAUSING CALLS: collectPayload and applyResult touch the catalog and
-- therefore PAUSE. They must never be called from inside a pcall – see
-- the note in MediaWikiOAuth.lua and the SDK findings in the project
-- notes. Everything above the "Catalog side" divider is pure Lua and
-- safe anywhere; the standalone tests extract exactly that part.

local LrPrefs = import 'LrPrefs'
local LrPathUtils = import 'LrPathUtils'
local json = require 'JSON'
local LrFileUtils = import 'LrFileUtils'

local MediaWikiSdcData = {}

--------------------------------------------------------------------------------
-- Pure helpers (no SDK use, no pausing – extracted verbatim by the tests)
--------------------------------------------------------------------------------

local function trim(s)
	return (tostring(s or ''):gsub('^%s*(.-)%s*$', '%1'))
end

local function filled(s)
	return trim(s) ~= ''
end

local function normalizeQid(v)
	local head = tostring(v or ''):match('^([^#]+)') or ''
	local qid = trim(head):match('^[Qq](%d+)$')
	return qid and ('Q' .. qid) or ''
end

local function effectiveSdcValue(sidebarValue, descAllValue)
	if filled(sidebarValue) then return sidebarValue end
	return descAllValue or ''
end

-- Die beiden Ueberschriften, mit denen der Editor das Feld sichtbar in
-- strukturierte Daten und Wikitext teilt. Sie stehen im gespeicherten Text,
-- damit man sie im Metadaten-Bedienfeld sieht; beim Einlesen fliegen sie
-- wieder raus, sonst landeten sie im Freitext und wuerden sich mit jedem
-- Durchlauf vermehren.
MediaWikiSdcData.HEAD_SDC = '# Structured Data'
MediaWikiSdcData.HEAD_WIKI = '# Wikitext'

local function isHeading(line)
	local l = trim(line)
	return l == MediaWikiSdcData.HEAD_SDC or l == MediaWikiSdcData.HEAD_WIKI
end

MediaWikiSdcData.isHeading = isHeading

local function parseDescriptionAll(text)
	text = text or ''
	text = text:gsub('\r\n', '\n'):gsub('\r', '\n')
	local captions, depicts, createdDuring, eventTemplate, gallery = {}, '', '', '', ''
	local freeLines = {}
	for line in (text .. '\n'):gmatch('(.-)\n') do
		local handled = isHeading(line)
		local lang, val = line:match('^caption_([%a][%w%-]*)=(.*)$')
		if lang then captions[lang:lower()] = val; handled = true end
		if not handled then
			local dv = line:match('^depicts=(.*)$')
			if dv then
				dv = trim(dv)
				if dv ~= '' then depicts = (depicts == '') and dv or (depicts .. '; ' .. dv) end
				handled = true
			end
		end
		if not handled then
			local cv = line:match('^created_during=(.*)$')
			if cv then
				cv = trim(cv)
				if cv ~= '' then createdDuring = (createdDuring == '') and cv or (createdDuring .. '; ' .. cv) end
				handled = true
			end
		end
		if not handled then
			-- Vorlage der Veranstaltung, z. B.
			-- {{WikiPortraits Venice Film Festival 2026}}. Sie steht als
			-- eigener Schluessel im Block, damit sie beim Hochladen NICHT in
			-- der Beschreibung landet, sondern hinter der Infobox.
			local ev = line:match('^event_template=(.*)$')
			if ev then
				ev = trim(ev)
				if ev ~= '' then eventTemplate = ev end
				handled = true
			end
		end
		if not handled then
			-- Galerieseite fuer genau dieses Foto (Veranstaltungs-Set). Wie
			-- die Vorlage ein eigener Schluessel und kein Freitext; beim
			-- Hochladen ersetzt sie die Galerie aus dem Export-Dialog.
			local gv = line:match('^gallery=(.*)$')
			if gv then
				gv = trim(gv)
				if gv ~= '' then gallery = gv end
				handled = true
			end
		end
		if not handled then freeLines[#freeLines + 1] = line end
	end
	while #freeLines > 0 and trim(freeLines[#freeLines]) == '' do table.remove(freeLines) end
	while #freeLines > 0 and trim(freeLines[1]) == '' do table.remove(freeLines, 1) end
	return captions, depicts, createdDuring, table.concat(freeLines, '\n'), eventTemplate, gallery
end

local function injectPayload(html, jsonText)
	local startMark = '/*__PAYLOAD_START__*/'
	local endMark = '/*__PAYLOAD_END__*/'
	local a = html:find(startMark, 1, true)
	local b = html:find(endMark, 1, true)
	if not a or not b or b < a then
		return nil, 'Die Vorlage enthält keine Platzhalter-Markierungen.'
	end
	jsonText = jsonText:gsub('<', '\\u003C')
	return html:sub(1, a - 1)
		.. startMark .. '\nvar PAYLOAD = ' .. jsonText .. ';\n'
		.. html:sub(b)
end

local function pathToFileUrl(path)
	local p = tostring(path or ''):gsub('\\', '/')
	if not p:match('^/') then p = '/' .. p end
	p = p:gsub('[%%%s"<>|^`{}%[%]]', function(ch)
		return string.format('%%%02X', string.byte(ch))
	end)
	return 'file://' .. p
end

-- Describes a result in one sentence, for the confirmation dialog.
local function describeResult(result)
	local qids = 0
	for token in tostring(result.depicts or ''):gmatch('[^,;]+') do
		if normalizeQid(token) ~= '' then qids = qids + 1 end
	end
	local caps = 0
	if type(result.captions) == 'table' then
		for _ in pairs(result.captions) do caps = caps + 1 end
	end
	local cats = 0
	for token in tostring(result.categories or ''):gmatch('[^;]+') do
		if trim(token) ~= '' then cats = cats + 1 end
	end
	return LOC("$$$/LrMediaWiki/Editor/ResultSummary=Depicts: ^1, captions: ^2, categories: ^3.",
		tostring(qids), tostring(caps), tostring(cats))
end

-- A 32 character hexadecimal session token. Deliberately built from
-- math.random rather than LrDigest: this needs no SDK feature at all, so
-- there is nothing here that could behave differently in a future
-- Lightroom version. It is not a cryptographic secret – it only has to be
-- unguessable for a local process during one Lightroom session.
local function makeToken(seedExtra)
	-- NOTE the extra parentheses around the gsub: gsub returns TWO values,
	-- and tonumber's second argument is the number base. Without them,
	-- tonumber would be handed a base and return nil (or worse, misparse).
	local extra = tonumber((tostring(seedExtra or ''):gsub('%D', ''))) or 0
	local seed = (os.time() + extra + math.floor((os.clock() or 0) * 1000000)) % 2147483647
	math.randomseed(seed)
	-- Throw the first few away: some Lua 5.1 builds return a very
	-- predictable first value after seeding.
	for _ = 1, 5 do math.random() end
	local hex = {}
	for i = 1, 32 do
		hex[i] = string.format('%x', math.random(0, 15))
	end
	return table.concat(hex)
end

-- Gelernte Fuegungen ("Q123|de" -> "bei der") werden als flache Tabelle in
-- den Voreinstellungen gehalten. Zwei getrennte Tabellen (Schluessel und
-- Werte) statt JSON, weil LrPrefs verschachtelte Tabellen nicht zuverlaessig
-- ueber Sitzungsgrenzen traegt und wir hier keinen JSON-Kodierer brauchen.
-- mergeConnectors ist REIN: es nimmt alt und neu und gibt das Ergebnis
-- zurueck, ohne irgendetwas zu schreiben.
local function mergeConnectors(old, incoming)
	local out = {}
	if type(old) == 'table' then
		for k, v in pairs(old) do
			if type(k) == 'string' and type(v) == 'string' then out[k] = v end
		end
	end
	if type(incoming) == 'table' then
		for k, v in pairs(incoming) do
			-- Nur plausible Schluessel uebernehmen: Qzahl|sprachcode.
			if type(k) == 'string' and k:match('^Q%d+|%a%a[%w%-]*$')
			   and type(v) == 'string' then
				local value = trim(v)
				if value == '' then
					out[k] = nil  -- geleert heisst: wieder vergessen
				else
					out[k] = value
				end
			end
		end
	end
	return out
end

-- Welche Mac-Programmdatei in welcher Reihenfolge? Bei BEKANNTER Architektur
-- genau eine Scheibe, damit nicht zwei Fassungen hintereinander gestartet
-- werden - das war der Fehler bis 2.0.42. "sdcbridge-mac" ist die universelle
-- Fassung (lipo), die auf beiden Architekturen laeuft; gibt es sie, braucht es
-- gar keine Erkennung. REIN, damit pruefbar.
local function macOrder(arch)
	local a = tostring(arch or ''):lower()
	if a:match('x86_64') or a:match('i386') then
		return { 'sdcbridge-mac', 'sdcbridge-mac-x86_64' }
	end
	if a:match('arm64') or a:match('aarch64') then
		return { 'sdcbridge-mac', 'sdcbridge-mac-arm64' }
	end
	-- Architektur unbekannt: universelle Fassung, dann beide Scheiben. Nur in
	-- diesem Fall wird ueberhaupt mehr als eine ausprobiert.
	return { 'sdcbridge-mac', 'sdcbridge-mac-arm64', 'sdcbridge-mac-x86_64' }
end

-- Veranstaltungs-Sets. REIN: sanitizeEventSets nimmt irgendeine Tabelle aus
-- der Seite und gibt eine bereinigte Liste zurueck (hoechstens 30 Sets,
-- hoechstens 30 Kategorien je Set, Texte gekuerzt, Steuerzeichen raus).
local MAX_SETS, MAX_SET_KATS, MAX_SET_TEXT = 30, 30, 300
local function setText(v)
	if type(v) ~= 'string' then return '' end
	v = v:gsub('[%z\1-\31]', ' ')
	v = trim(v)
	if #v > MAX_SET_TEXT then v = v:sub(1, MAX_SET_TEXT) end
	return v
end
local function sanitizeEventSets(t)
	local out, gesehen = {}, {}
	if type(t) ~= 'table' then return out end
	for _, s in ipairs(t) do
		if #out >= MAX_SETS then break end
		if type(s) == 'table' then
			local name = setText(s.name)
			if #name > 60 then name = name:sub(1, 60) end
			if name ~= '' and not gesehen[name:lower()] then
				gesehen[name:lower()] = true
				local kats = {}
				if type(s.categories) == 'table' then
					for _, c in ipairs(s.categories) do
						local k = setText(c)
						if k ~= '' and #kats < MAX_SET_KATS then kats[#kats + 1] = k end
					end
				end
				out[#out + 1] = {
					name = name,
					createdDuring = setText(s.createdDuring),
					eventTemplate = setText(s.eventTemplate),
					gallery = setText(s.gallery),
					categories = kats,
				}
			end
		end
	end
	return out
end

-- "2.1.19" from Info.lua; empty if that cannot be read. require does not
-- pause, so plain pcall is fine.
local function pluginVersion()
	local ok, info = pcall(function() return require 'Info' end)
	local v = ok and type(info) == 'table' and info.VERSION
	if type(v) ~= 'table' then return '' end
	return tostring(v.major) .. '.' .. tostring(v.minor) .. '.' .. tostring(v.revision)
end

-- Stores a list of sets from the page (sanitised, as ONE JSON text - LrPrefs
-- does not carry nested tables reliably). Returns true if stored. Neither
-- json nor LrPrefs pause, so plain pcall is fine.
function MediaWikiSdcData.storeEventSets(list)
	if type(list) ~= 'table' then return false end
	local sets = sanitizeEventSets(list)
	local ok, text = pcall(function() return json:encode(sets) end)
	if not ok or type(text) ~= 'string' then return false end
	local stored = pcall(function() MediaWikiSdcData.prefs().sdcEventSets = text end)
	return stored
end

function MediaWikiSdcData.loadEventSets()
	local text = MediaWikiSdcData.prefs().sdcEventSets
	if type(text) ~= 'string' or text == '' then return {} end
	local ok, t = pcall(function() return json:decode(text) end)
	if not ok then return {} end
	return sanitizeEventSets(t)
end

MediaWikiSdcData.sanitizeEventSets = sanitizeEventSets
MediaWikiSdcData.trim = trim
MediaWikiSdcData.filled = filled
MediaWikiSdcData.normalizeQid = normalizeQid
MediaWikiSdcData.effectiveSdcValue = effectiveSdcValue
MediaWikiSdcData.parseDescriptionAll = parseDescriptionAll
MediaWikiSdcData.injectPayload = injectPayload
MediaWikiSdcData.pathToFileUrl = pathToFileUrl
-- Builds the text of description_all, line for line like buildWikitext() in
-- the editor page. Pure.
local function composeRaw(v)
	local lines, done = {}, {}
	local captions = v.captions or {}
	local function caption(lang)
		if not done[lang] and filled(captions[lang]) then
			lines[#lines + 1] = 'caption_' .. lang .. '=' .. trim(captions[lang])
		end
		done[lang] = true
	end
	for _, lang in ipairs({ 'de', 'en', 'fr', 'it' }) do caption(lang) end
	local others = {}
	for lang in pairs(captions) do
		if not done[lang] then others[#others + 1] = lang end
	end
	table.sort(others)
	for _, lang in ipairs(others) do caption(lang) end
	for token in tostring(v.depicts or ''):gmatch('[^;]+') do
		if filled(token) then lines[#lines + 1] = 'depicts=' .. trim(token) end
	end
	if filled(v.createdDuring) then lines[#lines + 1] = 'created_during=' .. trim(v.createdDuring) end
	if filled(v.eventTemplate) then lines[#lines + 1] = 'event_template=' .. trim(v.eventTemplate) end
	if filled(v.gallery) then lines[#lines + 1] = 'gallery=' .. trim(v.gallery) end
	if #lines > 0 then table.insert(lines, 1, MediaWikiSdcData.HEAD_SDC) end
	local free = trim(v.freetext)
	if free ~= '' then
		if #lines > 0 then lines[#lines + 1] = '' end
		lines[#lines + 1] = MediaWikiSdcData.HEAD_WIKI
		lines[#lines + 1] = free
	end
	return table.concat(lines, '\n')
end

-- "To all selected photos": what one of the OTHER photos gets. A field left
-- empty in the editor changes nothing there - the photo keeps its own value
-- (captions: language by language). own = the photo's current plug-in fields.
-- Pure. Returns the fields to write.
local function mergeForOther(result, own)
	local captions, depicts, createdDuring, freetext, eventTemplate, gallery =
		MediaWikiSdcData.parseDescriptionAll(own.description_all)
	if filled(own.caption_en) and not filled(captions.en) then captions.en = own.caption_en end
	local function pick(new, old)
		if filled(new) then return trim(new) end
		return trim(old)
	end
	if type(result.captions) == 'table' then
		for lang, text in pairs(result.captions) do
			if filled(text) then captions[tostring(lang):lower()] = trim(text) end
		end
	end
	local v = {
		captions = captions,
		depicts = pick(result.depicts, effectiveSdcValue(own.depicts, depicts)),
		createdDuring = pick(result.createdDuring, effectiveSdcValue(own.created_during, createdDuring)),
		freetext = pick(result.freetext, freetext),
		eventTemplate = pick(result.eventTemplate, eventTemplate),
		gallery = pick(result.gallery, gallery),
	}
	return {
		description_all = composeRaw(v),
		categories = pick(result.categories, own.categories),
		depicts = v.depicts,
		created_during = v.createdDuring,
		caption_en = trim(captions.en),
	}
end

MediaWikiSdcData.composeRaw = composeRaw
MediaWikiSdcData.mergeForOther = mergeForOther

-- Entscheidet REIN, ob und auf wie viele Fotos geschrieben wird. Getrennt
-- von jedem Katalogzugriff, damit die Regel ausserhalb von Lightroom
-- geprueft werden kann.
--   wunsch    result.applyToAll (die Ankreuzung in der Seite)
--   erwartet  result.photoCount – wie viele Fotos die Seite markiert SAH
--   jetzt     wie viele gerade wirklich markiert sind
-- Rueckgabe: 'single' | 'all' | 'mismatch'
-- 'mismatch' heisst: der Nutzer hat die Auswahl zwischen Oeffnen und
-- Speichern geaendert. Dann wird GAR NICHTS geschrieben - auf eine andere
-- Menge zu schreiben als die, die er beim Ankreuzen vor sich hatte, waere
-- genau der Fehler, den die Ankreuzung verhindern soll.
local function applyScope(wunsch, erwartet, jetzt)
	if not wunsch then return 'single' end
	erwartet = tonumber(erwartet) or 0
	jetzt = tonumber(jetzt) or 0
	if erwartet < 2 or jetzt < 2 then return 'single' end
	if erwartet ~= jetzt then return 'mismatch' end
	return 'all'
end

MediaWikiSdcData.applyScope = applyScope
MediaWikiSdcData.describeResult = describeResult
MediaWikiSdcData.makeToken = makeToken
MediaWikiSdcData.mergeConnectors = mergeConnectors
MediaWikiSdcData.macOrder = macOrder

--------------------------------------------------------------------------------
-- Workflows file (~/LrMediaWiki2/workflows.toml)
--------------------------------------------------------------------------------
--
-- The file is the user's own configuration for the browser editor: which
-- sections a workflow hides, what it prefills, which examples it shows.
-- Parsed BY THE PAGE (one parser, testable outside the browser); Lightroom
-- only carries the raw text. Created once from a template, then NEVER
-- overwritten, so it survives updates. None of the calls here pause:
-- LrPathUtils, LrFileUtils.exists and io.* are all measured as safe.


-- Returns the raw file text, creating directory and template on first use.
-- Any failure returns '' – the editor then simply shows no workflows, and
-- the page reports a parse problem only for a file that actually exists.
-- Zwei Dateien:
--   <Zusatzmodul>/workflows.toml   mitgeliefert, bei jedem Update ersetzt
--   <Einstellungen>/workflows-eigene.toml   gehoert dem Nutzer
--
-- Die eigene Datei liegt im Einstellungsordner von Lightroom, nicht im
-- Zusatzmodul-Ordner: der wird beim Update komplett ersetzt. Damit ist auch
-- keine Spiegelung mehr noetig, die es bis 2.0.60 gab.
--
-- Gelesen wird beides und einfach hintereinandergehaengt; ein Block, dessen
-- `schluessel` schon vorkam, ERSETZT den frueheren an dessen Stelle. Damit
-- gilt: gleicher Schluessel gewinnt, neue kommen dazu - und zwar in beiden
-- Lesern, ohne dass irgendwo eine zweite Zusammenfuehrung noetig waere.

local EIGENE = 'workflows-eigene.toml'

-- Ordner des Zusatzmoduls. _PLUGIN.path ist dokumentiert, auf dieser
-- Installation aber nicht gemessen - deshalb abgesichert.
function MediaWikiSdcData.pluginDir()
	local ok, p = pcall(function() return _PLUGIN.path end)
	if ok and type(p) == 'string' and p ~= '' then return p end
	return nil
end

-- Einstellungsordner: der uebliche Platz fuer Dateien, die ein Zusatzmodul
-- dauerhaft braucht. 'appData' ist Lightrooms eigener Anwendungsordner
-- (macOS ~/Library/Application Support/Adobe/Lightroom, Windows
-- %APPDATA%\Adobe\Lightroom). Darin ein eigener Unterordner, damit nichts
-- mit anderen Zusatzmodulen kollidiert. Faellt der Aufruf aus, wird der
-- Persoenliche Ordner genommen - der Editor zeigt den benutzten Pfad an.
function MediaWikiSdcData.settingsDir()
	local ok, base = pcall(function()
		return LrPathUtils.getStandardFilePath('appData')
	end)
	if not (ok and type(base) == 'string' and base ~= '') then
		local home = LrPathUtils.getStandardFilePath('home')
		if not home or home == '' then return nil end
		base = home
	end
	return LrPathUtils.child(base, 'LrMediaWiki2')
end

function MediaWikiSdcData.workflowsPath()
	local dir = MediaWikiSdcData.pluginDir()
	if not dir then return nil end
	return LrPathUtils.child(dir, 'workflows.toml')
end

function MediaWikiSdcData.workflowsUserPath()
	local dir = MediaWikiSdcData.settingsDir()
	if not dir then return nil end
	return LrPathUtils.child(dir, EIGENE)
end

local function readFileOrNil(path)
	if not path then return nil end
	local f = io.open(path, 'rb')
	if not f then return nil end
	local text = f:read('*a')
	f:close()
	return text
end

local function writeFile(path, text)
	if not path then return false end
	local dir = LrPathUtils.parent(path)
	if dir and not LrFileUtils.exists(dir) then
		LrFileUtils.createAllDirectories(dir)
	end
	local f = io.open(path, 'wb')
	if not f then return false end
	f:write(text)
	f:close()
	return true
end

-- Frueher benutzte Ablageorte, in der Reihenfolge, in der sie gelten sollen.
-- Wer eine davon bearbeitet hat, soll seine Aenderungen behalten.
local function altePfade()
	local liste = {}
	local plug = MediaWikiSdcData.pluginDir()
	if plug then liste[#liste + 1] = LrPathUtils.child(plug, EIGENE) end  -- 2.0.60
	local home = LrPathUtils.getStandardFilePath('home')
	if home and home ~= '' then
		local d = LrPathUtils.child(home, 'LrMediaWiki2')
		liste[#liste + 1] = LrPathUtils.child(d, EIGENE)            -- Spiegel 2.0.60
		liste[#liste + 1] = LrPathUtils.child(d, 'workflows.toml')  -- bis 2.0.59
	end
	return liste
end

-- Returns text, note. `note` is EMPTY when all went well and otherwise says
-- in one sentence what stopped us - the page shows it, so a file that never
-- appears can no longer fail invisibly.
function MediaWikiSdcData.readWorkflowsToml()
	local basis = readFileOrNil(MediaWikiSdcData.workflowsPath())
	local note = ''
	if basis == nil then
		basis = ''
		note = 'Mitgelieferte workflows.toml nicht gefunden / shipped '
			.. 'workflows.toml not found'
	end

	local userPath = MediaWikiSdcData.workflowsUserPath()
	local eigene = readFileOrNil(userPath)

	if eigene == nil then
		local alte = altePfade()
		for i = 1, #alte do
			local text = readFileOrNil(alte[i])
			if text ~= nil then
				if writeFile(userPath, text) then
					eigene = text
					note = 'Eigene Workflows uebernommen aus ' .. alte[i]
				end
				break
			end
		end
	end

	if eigene ~= nil and eigene ~= '' then
		return basis .. '\n' .. eigene, note
	end
	return basis, note
end

--------------------------------------------------------------------------------
-- Preferences
--------------------------------------------------------------------------------

-- Fetched on demand rather than at load time, so that a problem here can
-- never keep the whole file from loading. LrPrefs does not pause, so the
-- pcall is safe.
function MediaWikiSdcData.prefs()
	local ok, p = pcall(function() return LrPrefs.prefsForPlugin(nil) end)
	if ok and type(p) == 'table' then return p end
	return {}
end

--------------------------------------------------------------------------------
-- Catalog side – PAUSING, never call from inside a pcall
--------------------------------------------------------------------------------

function MediaWikiSdcData.collectPayload(photo, photoCount)
	local workflowsText, workflowsNote = MediaWikiSdcData.readWorkflowsToml()
	local descAll = photo:getPropertyForPlugin(_PLUGIN, 'description_all') or ''
	local categories = photo:getPropertyForPlugin(_PLUGIN, 'categories') or ''
	local depictsField = photo:getPropertyForPlugin(_PLUGIN, 'depicts') or ''
	local createdField = photo:getPropertyForPlugin(_PLUGIN, 'created_during') or ''
	local captions, depicts, createdDuring, freetext, eventTemplate, gallery = parseDescriptionAll(descAll)
	local captionEn = photo:getPropertyForPlugin(_PLUGIN, 'caption_en') or ''
	if filled(captionEn) and not filled(captions.en) then captions.en = captionEn end
	return {
		fileName = photo:getFormattedMetadata('fileName') or '',
		photoCount = photoCount or 1,
		-- Travels to the page and comes back with the result. The bridge
		-- refuses to write a result whose key no longer matches the photo
		-- Lightroom is on, so a result can never land on the wrong photo
		-- after the user has moved on.
		photoKey = MediaWikiSdcData.photoKey(photo),
		returnPort = 0,  -- unused; kept so an older page still loads
		token = '',
		-- Interface language of the editor page. Empty means "let the page
		-- decide from the browser"; once the user picks one in the page it
		-- comes back with the result and is remembered from then on.
		uiLang = MediaWikiSdcData.prefs().sdcEditorLang or '',
		-- Workflows: raw file text, parsed by the page; the chosen key
		-- travels back with the result and is remembered like uiLang.
		workflowsToml = workflowsText,
		-- Damit die Seite sagen kann, WO die Datei liegt, und warum es
		-- gegebenenfalls nicht geklappt hat.
		-- Der Editor nennt den Pfad der EIGENEN Datei – die ist die, die
		-- der Nutzer bearbeitet.
		workflowsPath = MediaWikiSdcData.workflowsUserPath() or '',
		workflowsNote = workflowsNote,
		workflow = MediaWikiSdcData.prefs().sdcWorkflow or '',
		-- Voreinstellung des Hakens „auf alle markierten“. Die Seite zeigt
		-- ihn ohnehin nur bei mehr als einem Foto.
		-- Voreinstellung EIN (Wunsch 02.09.2026): bei Mehrfachauswahl ist das
		-- Verteilen der Regelfall. Nur ein ausdrueckliches false schaltet ab,
		-- ein noch nie gesetzter Wert (nil) gilt als ein.
		applyToAll = MediaWikiSdcData.prefs().sdcApplyToAll ~= false,
		depicts = effectiveSdcValue(depictsField, depicts),
		createdDuring = effectiveSdcValue(createdField, createdDuring),
		categories = categories,
		captions = captions,
		freetext = freetext,
		eventTemplate = eventTemplate,
		gallery = gallery,
		-- Veranstaltungs-Sets (Name, Q-Nummer, Vorlage, Galerie, Kategorien).
		-- Als EIN JSON-Text in den Voreinstellungen, weil LrPrefs
		-- verschachtelte Tabellen nicht zuverlaessig traegt.
		eventSets = MediaWikiSdcData.loadEventSets(),
		-- Shown small next to the editor's heading.
		pluginVersion = pluginVersion(),
		-- Gelernte Fuegungen fuer den Satzbau. Gehen mit und kommen mit dem
		-- Ergebnis zurueck; die Seite darf sie nicht selbst dauerhaft halten,
		-- weil ihre Herkunft bei jedem Start der Bruecke einen neuen Port
		-- bekommt und der Browserspeicher damit jedes Mal leer waere.
		-- Zuletzt benutzte Eintraege fuer Zeigt und Entstanden bei. Sie
		-- liegen in den Voreinstellungen, ueberleben also Fotowechsel und
		-- Neustart; die Seite zeigt sie beim Klick ins leere Suchfeld.
		recent = {
			depicts = MediaWikiSdcData.prefs().sdcRecentDepicts or {},
			createdDuring = MediaWikiSdcData.prefs().sdcRecentCreatedDuring or {},
			categories = MediaWikiSdcData.prefs().sdcRecentCategories or {},
			eventTemplate = MediaWikiSdcData.prefs().sdcRecentEventTemplate or {},
		},
		connectors = MediaWikiSdcData.prefs().sdcConnectors or {},
		-- Gelernte Anzeigeformen (gebeugte Fassung des Veranstaltungsnamens).
		-- Gleiche Schluesselform wie die Fuegungen, deshalb dieselbe reine
		-- Zusammenfuehrung.
		forms = MediaWikiSdcData.prefs().sdcEventForms or {},
	}
end

-- photos: entweder EIN Foto oder eine Liste von Fotos. Alle Schreibzugriffe
-- laufen in EINEM withWriteAccessDo, damit ein Widerruf in Lightroom die
-- ganze Uebernahme zurueckholt und nicht Foto fuer Foto.
local MAX_VERLAUF = 8

-- Fuegt die Eintraege aus einer Semikolon-Liste vorn in den Verlauf ein.
-- Vergleich ueber die Q-Nummer, damit derselbe Eintrag mit anderer
-- Beschriftung nicht doppelt erscheint.
-- Art des Wertes, den ein Verlauf fuehrt. Frueher galt fuer alle vier
-- Verlaeufe dieselbe Regel, und das war an zwei Stellen falsch:
--
--   * Die Q-Nummer am Anfang entschied ueber Dubletten - auch bei
--     KATEGORIEN. "Q1 Tower, Gold Coast" und "Q1 Building" sind beides
--     echte Commons-Kategorien; sie galten als derselbe Eintrag, und einer
--     verschwand aus dem Verlauf.
--   * Getrennt wurde immer am Semikolon - auch bei der VORLAGE der
--     Veranstaltung, die ein EINZELWERT ist. Ein Semikolon in einem
--     Vorlagenparameter zerlegte sie in zwei Verlaufszeilen.
--
-- 'qid'   = Liste mit Q-Nummern (Zeigt, Entstanden bei)
-- 'liste' = Liste freien Textes  (Kategorien)
-- 'wert'  = ein einzelner Wert   (Vorlage der Veranstaltung)
local VERLAUFSART = {
	sdcRecentDepicts       = 'qid',
	sdcRecentCreatedDuring = 'qid',
	sdcRecentCategories    = 'liste',
	sdcRecentEventTemplate = 'wert',
}

function MediaWikiSdcData.merkeVerlauf(schluessel, liste)
	if type(liste) ~= 'string' or liste == '' then return end
	local art = VERLAUFSART[schluessel] or 'liste'
	local alt = MediaWikiSdcData.prefs()[schluessel] or {}
	local neu, gesehen = {}, {}
	local function nummer(eintrag)
		-- Nur wo wirklich Q-Nummern stehen, entscheidet die Nummer: dieselbe
		-- Nummer mit anderer Beschriftung ist derselbe Eintrag. Sonst
		-- vergleicht die Kleinschreibung des ganzen Textes, damit
		-- "Berlinale 2026" und "berlinale 2026" eine Zeile bleiben.
		if art == 'qid' then
			local q = tostring(eintrag):match('^%s*([Qq]%d+)')
			if q then return q:upper() end
		end
		return tostring(eintrag):lower()
	end
	local function anhaengen(eintrag)
		eintrag = tostring(eintrag):gsub('^%s+', ''):gsub('%s+$', '')
		if eintrag == '' or #neu >= MAX_VERLAUF then return end
		local n = nummer(eintrag)
		if gesehen[n] then return end
		gesehen[n] = true
		neu[#neu + 1] = eintrag
	end
	if art == 'wert' then
		anhaengen(liste)
	else
		for teil in liste:gmatch('[^;]+') do anhaengen(teil) end
	end
	for i = 1, #alt do anhaengen(alt[i]) end
	MediaWikiSdcData.prefs()[schluessel] = neu
end

function MediaWikiSdcData.applyResult(catalog, photos, result)
	-- Remember the interface language the user worked in, so the next call
	-- opens in the same one.
	local lang = trim(result.uiLang or '')
	if lang ~= '' and lang:match('^%a%a[%w%-]*$') then
		pcall(function() MediaWikiSdcData.prefs().sdcEditorLang = lang end)
	end
	-- Chosen workflow, remembered like the language. An empty string is a
	-- deliberate choice ("no workflow") and is stored as such.
	if type(result.workflow) == 'string' and #result.workflow <= 100
	   and (result.workflow == '' or result.workflow:match('^[%w_%-]+$')) then
		pcall(function() MediaWikiSdcData.prefs().sdcWorkflow = result.workflow end)
	end
	if type(result.applyToAll) == 'boolean' then
		pcall(function()
			MediaWikiSdcData.prefs().sdcApplyToAll = result.applyToAll
		end)
	end
	-- Fuegungen zusammenfuehren, bevor der Katalog angefasst wird: das sind
	-- Voreinstellungen, kein Katalogschreibzugriff.
	if type(result.connectors) == 'table' then
		local merged = MediaWikiSdcData.mergeConnectors(
			MediaWikiSdcData.prefs().sdcConnectors, result.connectors)
		pcall(function() MediaWikiSdcData.prefs().sdcConnectors = merged end)
	end
	if type(result.forms) == 'table' then
		local mergedForms = MediaWikiSdcData.mergeConnectors(
			MediaWikiSdcData.prefs().sdcEventForms, result.forms)
		pcall(function() MediaWikiSdcData.prefs().sdcEventForms = mergedForms end)
	end

	-- Veranstaltungs-Sets: die Seite schickt immer die GANZE Liste, auch die
	-- leere (Loeschen des letzten Sets). Fehlt das Feld, bleibt alles wie es ist.
	if type(result.eventSets) == 'table' then
		MediaWikiSdcData.storeEventSets(result.eventSets)
	end

	-- Ein einzelnes Foto wie eine Liste mit einem Eintrag behandeln.
	local list = photos
	if type(list) ~= 'table' or list.catalog ~= nil or #list == 0 then
		list = { photos }
	end

	-- Verlauf fortschreiben: die gerade benutzten Eintraege wandern nach
	-- vorn, Dubletten fliegen raus, mehr als MAX_VERLAUF wird abgeschnitten.
	-- Nur was der Nutzer WIRKLICH ausgewaehlt hat, nichts Geratenes.
	MediaWikiSdcData.merkeVerlauf('sdcRecentDepicts', result.depicts)
	MediaWikiSdcData.merkeVerlauf('sdcRecentCreatedDuring', result.createdDuring)
	MediaWikiSdcData.merkeVerlauf('sdcRecentCategories', result.categories)
	MediaWikiSdcData.merkeVerlauf('sdcRecentEventTemplate', result.eventTemplate)

	local caps = result.captions
	local captionEn = type(caps) == 'table' and trim(caps.en or '') or nil

	-- The ACTIVE photo (the one shown in the editor) gets exactly what the
	-- editor shows, cleared fields included. The other selected photos get
	-- every FILLED field; an empty one leaves their own value alone (Harald,
	-- 22.12.2026). result.changed from the page is not evaluated.
	local activeKey = trim(result.photoKey or '')
	-- Loaded here, not at the top: the rest of this file runs without Lightroom.
	require('MediaWikiUtils').writeCatalog(catalog, LOC("$$$/LrMediaWiki/Editor/UndoName=LrMediaWiki: SDC from the browser"), function()
		for i = 1, #list do
			local p = list[i]
			if p then
				local fields
				if #list == 1 or (activeKey ~= '' and MediaWikiSdcData.photoKey(p) == activeKey) then
					fields = {
						description_all = trim(result.wikitext or ''),
						categories = trim(result.categories or ''),
						depicts = trim(result.depicts or ''),
						created_during = trim(result.createdDuring or ''),
						caption_en = captionEn,
					}
				else
					local own = {}
					for _, id in ipairs({ 'description_all', 'categories', 'depicts',
						'created_during', 'caption_en' }) do
						own[id] = p:getPropertyForPlugin(_PLUGIN, id) or ''
					end
					fields = mergeForOther(result, own)
				end
				for id, value in pairs(fields) do
					p:setPropertyForPlugin(_PLUGIN, id, value)
				end
			end
		end
	end)
	return #list
end

-- Identifies a photo for "has the selection changed?". localIdentifier is
-- documented but not used anywhere else in this plug-in, so there is a
-- fallback: tostring(photo) is unique per photo object as well. VERIFY on
-- a real catalog that the first branch is the one that runs.
function MediaWikiSdcData.photoKey(photo)
	if photo == nil then return '' end
	local ok, id = pcall(function() return photo.localIdentifier end)
	if ok and id ~= nil then return 'id:' .. tostring(id) end
	return 'obj:' .. tostring(photo)
end

return MediaWikiSdcData
