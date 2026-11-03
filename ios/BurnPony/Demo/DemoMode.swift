//
//  DemoMode.swift
//  BurnPony
//
//  App Store screenshot mode, driven by launch arguments from
//  BurnPonyUITests/SnapshotTests.swift (fastlane snapshot):
//
//    -demoScreen <id>   compose | double_bottom | options | share | sent
//    -skipOnboarding    marks the first-run tour as done before any view exists
//
//  The app builds each screen's state itself, so the UI test types and taps
//  nothing. Everything below the release stub is compiled into DEBUG builds
//  only: in Release `screen` is a constant nil and every hook that reads it
//  is dead code, so the shipped app has no demo path.
//
//  Demo data is device-local and invented: no real names, no real servers.
//  The Sent rows live in an in-memory store, so a screenshot run never
//  touches the notes on the simulator and never reads leftovers from an
//  earlier run.
//

import Foundation
import SwiftData

enum DemoMode {
    enum Screen: String {
        case compose
        case doubleBottom = "double_bottom"
        case options
        case share
        case sent
    }

    /// The screen being captured, or nil on a normal launch (always nil in
    /// Release).
    static var screen: Screen? {
        #if DEBUG
        return launchScreen
        #else
        return nil
        #endif
    }

    static var isActive: Bool { screen != nil }
}

#if DEBUG
extension DemoMode {

    private static let arguments = ProcessInfo.processInfo.arguments

    private static var launchScreen: Screen? {
        guard let index = arguments.firstIndex(of: "-demoScreen"),
              index + 1 < arguments.count else { return nil }
        return Screen(rawValue: arguments[index + 1])
    }

    // MARK: - Launch preparation

    /// Called from BurnPonyApp.init, after LanguageManager.bootstrap() and
    /// before any view exists.
    static func prepareLaunch() {
        guard isActive else { return }
        let defaults = UserDefaults.standard
        // snapshot reuses one simulator install for every language and every
        // run, so a tour finished (or replayed from Settings) earlier must
        // never decide what this launch shows.
        if arguments.contains("-skipOnboarding") {
            defaults.set(true, forKey: "onboardingCompleted")
            defaults.set(true, forKey: "onboardingUpgradeChecked")
        }
        // Launch-only settings: values in the argument domain win over the
        // stored ones for this process and are never written to disk, so the
        // simulator's own settings are left alone. Saved copies on, no age
        // limit, so the options sheet shows the toggle and the seeded copy
        // in Sent is never purged.
        var launchValues = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        launchValues[SavedCopyRetention.enabledKey] = true
        launchValues[SavedCopyRetention.maxAgeDaysKey] = 0
        defaults.setVolatileDomain(launchValues, forName: UserDefaults.argumentDomain)
    }

    // MARK: - Seeded store

    private static let idPrefix = "demo-"

    /// In-memory container holding the Sent rows for the screenshots.
    static func makeSeededContainer() -> ModelContainer {
        let schema = Schema([SentNote.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container: ModelContainer
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Could not create the demo ModelContainer: \(error)")
        }
        seed(container.mainContext)
        return container
    }

    /// Idempotent: earlier demo rows are deleted before the set is inserted.
    static func seed(_ context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<SentNote>())) ?? []
        for note in existing where note.id.hasPrefix(idPrefix) {
            context.delete(note)
        }

        let labels = content.labels
        let now = Date()
        let minute: TimeInterval = 60
        let hour: TimeInterval = 3_600
        let day: TimeInterval = 86_400

        func row(_ index: Int, createdAgo: TimeInterval, expiresIn: TimeInterval,
                 viewsAllowed: Int, viewsUsed: Int, receipt: Bool, password: Bool,
                 autoHide: Int = 0) -> SentNote {
            let note = SentNote(
                id: "\(idPrefix)\(index)",
                managementToken: "demo-token-\(index)",
                serverBaseURL: BurnPonyAPI.defaultBaseURL,
                createdAt: now.addingTimeInterval(-createdAgo),
                expiresAt: now.addingTimeInterval(expiresIn),
                viewsAllowed: viewsAllowed,
                receiptEnabled: receipt,
                hasPassword: password,
                autoHideSeconds: autoHide,
                label: labels[index],
                noteKind: "simple")
            note.viewsUsed = viewsUsed
            // Nothing to register: keeps PushManager away from these rows.
            note.pushRegistered = true
            return note
        }

        // Active, unopened, read receipt waiting.
        let wifi = row(0, createdAgo: 8 * minute, expiresIn: day - 8 * minute,
                       viewsAllowed: 1, viewsUsed: 0, receipt: true, password: false)

        // Active, opened once, with a receipt time and a passphrase.
        let door = row(1, createdAgo: 2 * hour, expiresIn: 2 * day,
                       viewsAllowed: 3, viewsUsed: 1, receipt: true, password: true, autoHide: 30)
        door.receiptTimes = [now.addingTimeInterval(-40 * minute)]

        // Active, with a saved copy. The bytes are a placeholder: the row only
        // checks for a copy, and the screenshot never opens it.
        let server = row(2, createdAgo: 26 * hour, expiresIn: 6 * day,
                         viewsAllowed: 1, viewsUsed: 0, receipt: false, password: false)
        server.savedCopy = Data([0x01] + Array(repeating: UInt8(0), count: 64))

        // Burned after its one view.
        let recovery = row(3, createdAgo: 3 * day, expiresIn: 4 * day,
                           viewsAllowed: 1, viewsUsed: 1, receipt: false, password: true)
        recovery.burned = true

        // Expired unopened.
        let alarm = row(4, createdAgo: 9 * day, expiresIn: -2 * day,
                        viewsAllowed: 1, viewsUsed: 0, receipt: false, password: false)
        alarm.goneFromServer = true

        for note in [wifi, door, server, recovery, alarm] {
            context.insert(note)
        }
        try? context.save()
    }

    // MARK: - Share screen

    /// A created note built locally for the share screen. The link has the
    /// real shape (22-character ID, 43-character key) but points at nothing:
    /// no request is made.
    static func createdNote() -> CreatedNote {
        let url = "\(BurnPonyAPI.defaultBaseURL)/n/Xq7vR2mKp9LwT4nB8cZs3d#k3VhN8qR2xLp7TmW9cYs4bJf6GdZ1aEo5uHiQ0nKtPw"
        return CreatedNote(
            id: "\(idPrefix)share",
            kind: .simple,
            links: [CreatedLink(label: nil, url: url, hasPassword: false)],
            expiresAt: Date().addingTimeInterval(86_400),
            availableAt: nil)
    }

    // MARK: - Localized demo text

    struct Content {
        /// Simple-mode note text on the compose, options and share screens.
        let secret: String
        /// Double bottom: the compartment you would hand over...
        let decoy: String
        /// ...and the one you would not.
        let real: String
        /// Sent rows, in seed order: Wi-Fi, door code, server login,
        /// recovery phrase, alarm code. labels[0] is also the label on the
        /// options screen.
        let labels: [String]
    }

    /// Passphrases for the two double-bottom compartments. Shown only as
    /// dots, so they are not localized; they must differ from each other or
    /// the form shows a validation error.
    static let decoyPassphrase = "blue-flowerpot"
    static let realPassphrase = "lockbox-shed-4831"

    /// Demo text in the language the app is showing.
    static var content: Content {
        contents[LanguageManager.shared.current] ?? contents[.en]!
    }

    private static let contents: [SupportedLanguage: Content] = [
        .en: Content(
            secret: "Wi-Fi: cabin-guest\nPassword: amber-lantern-42\n\nThe router is behind the bookshelf if it needs a restart.",
            decoy: "The spare key is under the blue flowerpot by the door.",
            real: "The real spare key is in the lockbox behind the shed. Code: 4831.",
            labels: ["Wi-Fi password for the cabin", "Door code", "Server login", "Recovery phrase", "Alarm code"]),
        .de: Content(
            secret: "WLAN: cabin-guest\nPasswort: amber-lantern-42\n\nDer Router steht hinter dem Bücherregal, falls er neu gestartet werden muss.",
            decoy: "Der Ersatzschlüssel liegt unter dem blauen Blumentopf neben der Tür.",
            real: "Der echte Ersatzschlüssel ist im Schlüsselsafe hinter dem Schuppen. Code: 4831.",
            labels: ["WLAN-Passwort für die Hütte", "Türcode", "Server-Login", "Wiederherstellungsphrase", "Alarmanlagen-Code"]),
        .es: Content(
            secret: "Wifi: cabin-guest\nContraseña: amber-lantern-42\n\nEl router está detrás de la estantería, por si hay que reiniciarlo.",
            decoy: "La llave de repuesto está debajo de la maceta azul junto a la puerta.",
            real: "La llave de repuesto de verdad está en la caja de llaves detrás del cobertizo. Código: 4831.",
            labels: ["Contraseña del wifi de la cabaña", "Código de la puerta", "Acceso al servidor", "Frase de recuperación", "Código de la alarma"]),
        .fr: Content(
            secret: "Wi-Fi : cabin-guest\nMot de passe : amber-lantern-42\n\nLe routeur est derrière la bibliothèque s'il faut le redémarrer.",
            decoy: "La clé de secours est sous le pot de fleurs bleu près de la porte.",
            real: "La vraie clé de secours est dans la boîte à clés derrière la remise. Code : 4831.",
            labels: ["Mot de passe Wi-Fi du chalet", "Code de la porte", "Accès au serveur", "Phrase de récupération", "Code de l'alarme"]),
        .it: Content(
            secret: "Wi-Fi: cabin-guest\nPassword: amber-lantern-42\n\nIl router è dietro la libreria, se serve riavviarlo.",
            decoy: "La chiave di scorta è sotto il vaso blu vicino alla porta.",
            real: "La vera chiave di scorta è nella cassetta portachiavi dietro il capanno. Codice: 4831.",
            labels: ["Password Wi-Fi della baita", "Codice della porta", "Accesso al server", "Frase di recupero", "Codice dell'allarme"]),
        .ja: Content(
            secret: "Wi-Fi：cabin-guest\nパスワード：amber-lantern-42\n\nルーターを再起動するときは、本棚の裏にあります。",
            decoy: "合鍵はドアの横の青い植木鉢の下にあります。",
            real: "本当の合鍵は物置の裏のキーボックスに入っています。暗証番号：4831",
            labels: ["山小屋のWi-Fiパスワード", "ドアの暗証番号", "サーバーのログイン情報", "リカバリーフレーズ", "警報装置の暗証番号"]),
        .ptBR: Content(
            secret: "Wi-Fi: cabin-guest\nSenha: amber-lantern-42\n\nO roteador fica atrás da estante, caso precise reiniciar.",
            decoy: "A chave reserva está embaixo do vaso azul ao lado da porta.",
            real: "A chave reserva de verdade está no cofre de chaves atrás do galpão. Código: 4831.",
            labels: ["Senha do Wi-Fi do chalé", "Código da porta", "Acesso ao servidor", "Frase de recuperação", "Código do alarme"]),
        .ru: Content(
            secret: "Wi-Fi: cabin-guest\nПароль: amber-lantern-42\n\nРоутер стоит за книжным шкафом, если его нужно перезагрузить.",
            decoy: "Запасной ключ лежит под синим цветочным горшком у двери.",
            real: "Настоящий запасной ключ в сейфе для ключей за сараем. Код: 4831.",
            labels: ["Пароль от Wi-Fi на даче", "Код от двери", "Доступ к серверу", "Фраза восстановления", "Код сигнализации"]),
        .zhHans: Content(
            secret: "Wi-Fi：cabin-guest\n密码：amber-lantern-42\n\n如果需要重启，路由器在书架后面。",
            decoy: "备用钥匙在门边的蓝色花盆下面。",
            real: "真正的备用钥匙在棚屋后面的钥匙盒里，密码：4831。",
            labels: ["小木屋的 Wi-Fi 密码", "门禁密码", "服务器登录信息", "恢复短语", "警报器密码"]),
    ]
}
#endif
