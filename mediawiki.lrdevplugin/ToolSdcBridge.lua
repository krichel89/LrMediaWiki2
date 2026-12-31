-- This file is part of the LrMediaWiki2 project and distributed under the
-- terms of the MIT license (see LICENSE.txt file in the project root
-- directory).
--
-- Switches the background bridge on and off and reports its state.
--
-- Deliberately built with LrDialogs.confirm rather than a LrView dialog:
-- confirm needs no view hierarchy, no bindings and no observers, so none
-- of the LrView quirks recorded in the project notes (push_button titles
-- do not update when bound, `visible` is ignored on row containers,
-- dropdowns cannot be opened programmatically) can apply here.
--
-- PAUSING: ensureRunning launches a process and waits for it, so it must
-- not be called from inside a pcall.

local LrDialogs = import 'LrDialogs'
local LrHttp = import 'LrHttp'
local LrTasks = import 'LrTasks'

local MediaWikiSdcBridge = require 'MediaWikiSdcBridge'

local TITLE = LOC("$$$/LrMediaWiki/Bridge/Title=LrMediaWiki2 – background app")

-- Die beiden Zustaende sind VERSCHIEDENE Dinge, und genau daran ist der alte
-- Text gescheitert ("Zustand: eingeschaltet" direkt neben "Laeuft gerade
-- nicht" liest sich wie ein Widerspruch):
--
--   eingeschaltet  dauerhafte Voreinstellung. Sie ueberlebt den Neustart und
--                  entscheidet, ob die App beim Start von Lightroom
--                  automatisch hochkommt.
--   aktiv          laeuft die App JETZT, in dieser Lightroom-Sitzung.
--
-- Eingeschaltet und trotzdem nicht aktiv ist der voellig normale Fall, wenn
-- der Start fehlgeschlagen ist oder man sie in dieser Sitzung angehalten hat.
local function statusText()
	local lines = {}

	lines[#lines + 1] = LOC("$$$/LrMediaWiki/Bridge/About=The background app keeps the editor page open and lets it^nfollow the photo selection.")
	lines[#lines + 1] = ''

	if MediaWikiSdcBridge.isEnabled() then
		lines[#lines + 1] = LOC("$$$/LrMediaWiki/Bridge/EnabledYes=Switched on permanently: YES^n  (starts automatically with Lightroom)")
	else
		lines[#lines + 1] = LOC("$$$/LrMediaWiki/Bridge/EnabledNo=Switched on permanently: NO^n  (does not start by itself)")
	end

	if MediaWikiSdcBridge.running and MediaWikiSdcBridge.port then
		lines[#lines + 1] = LOC("$$$/LrMediaWiki/Bridge/ActiveYes=Active now: YES, port ^1^n  Open editor pages: ^2", 
			tostring(MediaWikiSdcBridge.port), tostring(MediaWikiSdcBridge.subscribers or 0))
	else
		lines[#lines + 1] = LOC("$$$/LrMediaWiki/Bridge/ActiveNo=Active now: NO^n  (not running in this Lightroom session)")
	end

	if MediaWikiSdcBridge.lastError then
		lines[#lines + 1] = ''
		lines[#lines + 1] = LOC("$$$/LrMediaWiki/Bridge/LastError=Last error: ^1", tostring(MediaWikiSdcBridge.lastError))
	end

	lines[#lines + 1] = ''
	lines[#lines + 1] = LOC("$$$/LrMediaWiki/Bridge/WithoutApp=While it is not active, the SDC editor still works through the^nfile route. The page then just cannot follow the selection, and a^npage already open says itself that it is out of date.")
	lines[#lines + 1] = ''
	lines[#lines + 1] = LOC("$$$/LrMediaWiki/Bridge/LogFile=Log file of the app:^n^1", tostring(MediaWikiSdcBridge.bridgeLogPath()))

	return table.concat(lines, '\n')
end

LrTasks.startAsyncTask(function()

	local enabled = MediaWikiSdcBridge.isEnabled()
	local running = MediaWikiSdcBridge.running and MediaWikiSdcBridge.port ~= nil

	-- Die Beschriftungen sagen jeweils, WELCHE der beiden Ebenen sie
	-- anfassen: "dauerhaft" die Voreinstellung, "in dieser Sitzung" den
	-- laufenden Prozess. Vorher hiess es nur "Ausschalten" und "Jetzt
	-- starten", und daran war nicht zu erkennen, was womit passiert.
	local action, other
	if not enabled then
		action = LOC("$$$/LrMediaWiki/Bridge/ActEnable=Switch on permanently and start now")
		other = nil
	elseif running then
		action = LOC("$$$/LrMediaWiki/Bridge/ActDisableStop=Switch off permanently and stop")
		other = LOC("$$$/LrMediaWiki/Bridge/ActOpen=Open the editor page")
	else
		action = LOC("$$$/LrMediaWiki/Bridge/ActStart=Start now (stays switched on)")
		other = LOC("$$$/LrMediaWiki/Bridge/ActDisable=Switch off permanently")
	end

	local choice = LrDialogs.confirm(TITLE, statusText(), action, LOC("$$$/LrMediaWiki/Bridge/ActClose=Close"), other)

	if choice == 'cancel' then
		return
	end

	if not enabled and choice == 'ok' then
		MediaWikiSdcBridge.setEnabled(true)
		-- ensureRunning pauses – no pcall.
		if MediaWikiSdcBridge.ensureRunning() then
			LrDialogs.message(TITLE,
				LOC("$$$/LrMediaWiki/Bridge/Started=The background app is running on port ^1.^n^nFrom now on the SDC editor opens through it and follows the photo selection.", 
					tostring(MediaWikiSdcBridge.port)), 'info')
		else
			MediaWikiSdcBridge.setEnabled(false)
			LrDialogs.message(TITLE,
				LOC("$$$/LrMediaWiki/Bridge/StartFailedOff=Starting failed, the app stays switched off.^n^n^1", 
					tostring(MediaWikiSdcBridge.lastError or '?')),
				'critical')
		end
		return
	end

	if enabled and running then
		if choice == 'ok' then
			MediaWikiSdcBridge.setEnabled(false)
			MediaWikiSdcBridge.stop()
			LrDialogs.message(TITLE,
				LOC("$$$/LrMediaWiki/Bridge/StoppedSoon=Switched off. The app ends by itself within about three minutes, once it no longer hears from Lightroom."), 'info')
		elseif choice == 'other' then
			local url = MediaWikiSdcBridge.editorUrl()
			if url then
				pcall(function() LrHttp.openUrlInBrowser(url) end)
			end
		end
		return
	end

	-- enabled, but not running
	if choice == 'ok' then
		if MediaWikiSdcBridge.ensureRunning() then
			LrDialogs.message(TITLE,
				LOC("$$$/LrMediaWiki/Bridge/StartedShort=Started on port ^1.", tostring(MediaWikiSdcBridge.port)), 'info')
		else
			LrDialogs.message(TITLE,
				LOC("$$$/LrMediaWiki/Bridge/StartFailed=Starting failed.^n^n^1", 
					tostring(MediaWikiSdcBridge.lastError or '?')),
				'critical')
		end
	elseif choice == 'other' then
		MediaWikiSdcBridge.setEnabled(false)
		MediaWikiSdcBridge.stop()
		LrDialogs.message(TITLE, LOC("$$$/LrMediaWiki/Bridge/Off=Switched off."), 'info')
	end
end)
