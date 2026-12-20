import MediaPlayer

// MARK: - Remote command targets this player added

extension PlaybackViewModel {
    /// Adds `handler` to `command` and remembers the target, so this view model can later
    /// remove its own targets without touching another player's.
    func addRemoteCommandTarget(
        _ command: MPRemoteCommand,
        handler: @escaping @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
    ) {
        remoteCommandTargets.append((command, command.addTarget(handler: handler)))
    }

    /// Removes only the targets this view model added.
    func removeOwnRemoteCommandTargets() {
        for (command, target) in remoteCommandTargets { command.removeTarget(target) }
        remoteCommandTargets = []
    }
}
