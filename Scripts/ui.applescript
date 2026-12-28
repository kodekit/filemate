-- Uses FileMate's window the way a person does. Needs permission to control the Mac.
--   osascript ui.applescript click "Save"                clicks the first control with this name or value
--   osascript ui.applescript choose "Name" "Extension"   opens a pop-up by name or value and picks an item
--   osascript ui.applescript folder "/some/path"         picks a folder in the panel that is opening
--   osascript ui.applescript text                        prints every text and control in the window
on run arguments
	set verb_ to item 1 of arguments
	set wanted to ""
	if (count of arguments) > 1 then set wanted to item 2 of arguments
	my waitForWindow()
	if verb_ is "folder" then return my pickFolder(wanted)
	if verb_ is "text" then
		set found to ""
		repeat with entry in my controls()
			set found to found & (words_ of entry) & linefeed
		end repeat
		return found
	end if
	repeat 5 times
		repeat with entry in my controls()
			if (words_ of entry) contains ("|" & wanted & "|") and (role_ of entry) is in {"AXButton", "AXCheckBox", "AXMenuButton", "AXPopUpButton", "AXRadioButton", "AXSwitch"} then
				tell application "System Events"
					click (element_ of entry)
					if verb_ is "choose" then
						delay 1
						click menu item (item 3 of arguments) of menu 1 of (element_ of entry)
					end if
				end tell
				return
			end if
		end repeat
		delay 1
	end repeat
	error "There is no control “" & wanted & "”."
end run

on waitForWindow()
	repeat 30 times
		try
			tell application "System Events" to tell process "FileMate"
				set frontmost to true
				if exists window 1 then return
			end tell
		end try
		delay 1
	end repeat
	error "FileMate has no window or does not answer."
end waitForWindow

on pickFolder(path_)
	tell application "System Events" to tell process "FileMate"
		repeat 60 times
			if exists sheet 1 of window 1 then exit repeat
			delay 1
		end repeat
		if not (exists sheet 1 of window 1) then error "The panel did not open."
		delay 3
		keystroke "g" using {command down, shift down}
		delay 2
		keystroke path_
		delay 2
		key code 36
		delay 2
		key code 36
		repeat 10 times
			delay 1
			if not (exists sheet 1 of window 1) then return
		end repeat
		error "The panel did not close."
	end tell
end pickFolder

on controls()
	set found to {}
	tell application "System Events" to tell process "FileMate"
		set all_ to entire contents of window 1
		repeat with element in all_
			set role_ to ""
			set words_ to "|"
			try
				set role_ to role of element
			end try
			try
				set words_ to words_ & (name of element) & "|"
			end try
			try
				set words_ to words_ & (description of element) & "|"
			end try
			try
				set words_ to words_ & (value of element) & "|"
			end try
			set end of found to {element_:contents of element, role_:role_, words_:words_}
		end repeat
	end tell
	return found
end controls
