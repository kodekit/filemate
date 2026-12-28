-- Uses FileMate's window the way a person does. Needs permission to control the Mac.
--   osascript ui.applescript click "Dry Run"         clicks the first control with this name or value
--   osascript ui.applescript choose "Name" "Extension"   opens a pop-up by name or value and picks an item
--   osascript ui.applescript text                    prints every text and control in the window
--   osascript ui.applescript folder "/some/path"     picks a folder in an open panel
on run arguments
	set command to item 1 of arguments
	tell application "System Events" to tell process "FileMate"
		set frontmost to true
		if command is "folder" then
			delay 1
			keystroke "g" using {command down, shift down}
			delay 1
			keystroke item 2 of arguments
			delay 1
			key code 36
			delay 1.5
			key code 36
			delay 1
			return
		end if
		set found to ""
		repeat with element in (entire contents of window 1)
			set words_ to my wordsOf(element)
			if command is "text" then
				set found to found & words_ & linefeed
			else if words_ contains ("|" & item 2 of arguments & "|") then
				set kind_ to role of element
				if kind_ is in {"AXButton", "AXCheckBox", "AXMenuButton", "AXPopUpButton", "AXRadioButton"} then
					click element
					if command is "choose" then
						delay 0.7
						click menu item (item 3 of arguments) of menu 1 of element
					end if
					return
				end if
			end if
		end repeat
	end tell
	if command is "text" then return found
	error "There is no control “" & (item 2 of arguments) & "”."
end run

on wordsOf(element)
	set result_ to "|"
	tell application "System Events"
		try
			set result_ to (role of element) & "|"
		end try
		try
			set result_ to result_ & (name of element) & "|"
		end try
		try
			set result_ to result_ & (description of element) & "|"
		end try
		try
			set result_ to result_ & (value of element) & "|"
		end try
	end tell
	return result_
end wordsOf
