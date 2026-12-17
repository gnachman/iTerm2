package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.wire.RemoteCommand
import com.googlecode.iterm2.companion.wire.RemoteCommand.Content
import com.googlecode.iterm2.companion.wire.RemoteCommand.PermissionCategory

/** The permission a command needs. Port of RemoteCommand.Content.permissionCategory. */
val Content.permissionCategory: PermissionCategory
    get() = when (this) {
        Content.IsAtPrompt, Content.GetLastExitStatus, Content.GetTerminalSize, Content.GetShellType,
        Content.DetectSSHSession, Content.GetRemoteHostname, Content.GetUserIdentity, Content.GetCurrentDirectory,
        -> PermissionCategory.CHECK_TERMINAL_STATE
        is Content.ExecuteCommand -> PermissionCategory.RUN_COMMANDS
        is Content.GetCommandHistory, Content.GetLastCommand, Content.GetCommandBeforeCursor,
        is Content.SearchCommandHistory, is Content.GetCommandOutput, is Content.GetScreenContents,
        -> PermissionCategory.VIEW_CONTENTS
        is Content.SetClipboard -> PermissionCategory.WRITE_TO_CLIPBOARD
        is Content.InsertTextAtCursor, Content.DeleteCurrentLine, Content.RestartSession -> PermissionCategory.CONTROL_TERMINAL
        is Content.GetManPage -> PermissionCategory.VIEW_MANPAGES
        is Content.CreateFile -> PermissionCategory.WRITE_TO_FILESYSTEM
        is Content.SearchBrowser, is Content.LoadURL, is Content.WebSearch, Content.GetURL, is Content.ReadWebPage,
        -> PermissionCategory.ACT_IN_WEB_BROWSER
    }

/**
 * The argument worth showing the user when asked to approve [this]: the
 * command line, file name, URL, or query. Null when the request has none.
 */
val RemoteCommand.detail: String?
    get() = when (val c = content) {
        is Content.ExecuteCommand -> c.command
        is Content.SearchCommandHistory -> c.query
        is Content.SetClipboard -> c.text
        is Content.InsertTextAtCursor -> c.text
        is Content.GetManPage -> c.cmd
        is Content.CreateFile -> c.filename
        is Content.SearchBrowser -> c.query
        is Content.LoadURL -> c.url
        is Content.WebSearch -> c.query
        else -> null
    }
