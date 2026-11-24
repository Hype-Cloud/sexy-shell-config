-- Terminal.sdef codes let this compile on runners without a logged-in Terminal.
-- tdpr and tspr are the default and startup profiles; tprf is a settings set.
on run argv
    set operation to item 1 of argv
    set terminalPath to "/System/Applications/Utilities/Terminal.app"
    tell application terminalPath
        if operation is "default" then return «property pnam» of «property tdpr»
        if operation is "startup" then return «property pnam» of «property tspr»
        set profileName to item 2 of argv
        set terminalProfile to «class tprf» profileName
        if operation is "set" then set «property font» of terminalProfile to item 3 of argv
        return «property font» of terminalProfile
    end tell
end run
