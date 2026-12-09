# SSC proof of concept for issue #7: stands in for get.ps1 in the dispatch test.
# It asks one question like the installer would. A "no" throws, so $? is
# False; it never calls `exit`, which would close the user's window.
# It installs and changes nothing.

& {
    $answer = Read-Host 'Continue? [y/N]'
    if ($answer -eq 'y') { Write-Host 'answered yes' } else { throw 'answered no' }
}
