@{
    # Only fail on real problems. Style suggestions are not useful here.
    Severity = @('Error', 'Warning')

    ExcludeRules = @(
        # WiFiAutoFix is an interactive console tool: Write-Host is its user
        # interface. Status lines are meant for a human at a prompt, with
        # colour, and are never piped into another command.
        'PSAvoidUsingWriteHost'
    )
}
