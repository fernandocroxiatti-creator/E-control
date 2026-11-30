import AppKit
import Foundation
final class BackupDelegate: NSObject, NSApplicationDelegate {
    func showFailure() {
        DispatchQueue.main.async {
            NSSound.beep()
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Falha no backup do eControll"
            alert.informativeText = "O backup não foi concluído. Os backups anteriores foram preservados. Consulte o registro privado de execução antes de considerar a cópia atual protegida."
            alert.addButton(withTitle: "Entendi")
            let timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { _ in NSApplication.shared.abortModal() }
            alert.runModal()
            timer.invalidate()
            exit(1)
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--test-failure-alert") {
            showFailure()
            return
        }
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/eControll/continuity")
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage/OneDrive-Pessoal/eControll-Backups-Criptografados")
        DispatchQueue.global().async {
            do {
                // Native macOS consent is required. Never alter TCC or use broad disk access.
                _ = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/Library/Developer/CommandLineTools/usr/bin/python3")
                task.arguments = [base.appendingPathComponent("bin/daily_backup.py").path, "run", base.appendingPathComponent("config.json").path]
                try task.run(); task.waitUntilExit()
                if task.terminationStatus != 0 { self.showFailure() }
                else { exit(0) }
            } catch {
                fputs("FAIL: backup launcher cannot access authorized OneDrive folder or start reviewed runtime\n", stderr)
                self.showFailure()
            }
        }
    }
}
let app = NSApplication.shared
let delegate = BackupDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
