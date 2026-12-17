import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import YumeApplication
import YumeDomain

struct LibraryView: View {
    enum LayoutMode: String {
        case grid
        case list
    }

    let model: AppModel

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("library.layout.compact") private var compactLayout = LayoutMode.grid.rawValue
    @AppStorage("library.layout.regular") private var regularLayout = LayoutMode.grid.rawValue
    @State private var searchText = ""
    @State private var filterID: String?
    @State private var sort = LibrarySort.recentlyPlayed
    @State private var presentsFileImporter = false
    @State private var archivePassword = ""
    @State private var pendingDeletion: ImportedGame?
    @State private var pendingRename: ImportedGame?
    @State private var renameTitle = ""
    @State private var libraryOperationFailed = false
    @State private var artworkURLs: [GameID: URL] = [:]

    private var layout: LayoutMode {
        get {
            LayoutMode(rawValue: horizontalSizeClass == .regular ? regularLayout : compactLayout) ?? .grid
        }
        nonmutating set {
            if horizontalSizeClass == .regular {
                regularLayout = newValue.rawValue
            } else {
                compactLayout = newValue.rawValue
            }
        }
    }

    private var visibleGames: [ImportedGame] {
        let games = LibraryQuery(searchText: searchText, sort: sort).apply(to: model.games)
        guard let filterID, engineIDs.contains(filterID) else { return games }
        return games.filter { $0.engine.id.rawValue == filterID }
    }

    private var engineIDs: [String] {
        Set(model.games.map { $0.engine.id.rawValue }).sorted()
    }

    private var featured: ImportedGame? {
        guard searchText.isEmpty, filterID == nil else { return nil }
        let games = model.games.filter { $0.compatibilityStatus.permitsLaunch }
        let recent = games.filter { $0.lastPlayedAt != nil }
        return recent.max { ($0.lastPlayedAt ?? .distantPast) < ($1.lastPlayedAt ?? .distantPast) }
            ?? games.max { $0.importedAt < $1.importedAt }
    }

    var body: some View {
        Group {
            if model.isLoadingLibrary {
                ProgressView("library.loading")
            } else if model.libraryLoadFailed {
                ContentUnavailableView {
                    Label("library.error.title", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("library.error.message")
                } actions: {
                    Button("common.retry") {
                        Task { await model.reloadLibrary() }
                    }
                }
            } else if model.games.isEmpty {
                emptyLibrary
            } else if visibleGames.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else if layout == .grid {
                grid
            } else {
                list
            }
        }
        .navigationTitle("navigation.library")
        .onChange(of: engineIDs) { _, ids in
            if let filterID, !ids.contains(filterID) { self.filterID = nil }
        }
        .searchable(text: $searchText, prompt: "library.search.prompt")
        .toolbar { toolbarContent }
        .sheet(isPresented: $presentsFileImporter) {
            CopyingGameSourcePicker(isPresented: $presentsFileImporter) { urls in
                Task { await model.importSources(urls) }
            }
        }
        .overlay {
            if model.isImporting {
                ImportProgressOverlay(progress: model.importProgress)
            }
        }
        .alert(importAlertTitle, isPresented: importNoticeBinding) {
            Button("common.ok", role: .cancel) {
                model.dismissImportNotice()
            }
        } message: {
            Text(importAlertMessage)
        }
        .alert(archivePasswordTitle, isPresented: archivePasswordBinding) {
            SecureField("import.password.placeholder", text: $archivePassword)
                .textContentType(.password)
            Button("common.cancel", role: .cancel) {
                archivePassword = ""
                model.cancelArchivePassword()
            }
            Button("import.password.unlock") {
                let password = archivePassword
                archivePassword = ""
                model.submitArchivePassword(password)
            }
            .disabled(archivePassword.isEmpty)
        } message: {
            Text("import.password.message")
        }
        .sheet(isPresented: detectionChoiceBinding) {
            if let choice = model.detectionChoice {
                DetectionChoiceView(
                    candidates: choice.candidates,
                    choose: model.chooseDetection,
                    cancel: model.cancelDetectionChoice
                )
                .presentationDetents([.medium, .large])
                .interactiveDismissDisabled()
            }
        }
        .confirmationDialog(
            "import.duplicate.title",
            isPresented: duplicateChoiceBinding,
            titleVisibility: .visible
        ) {
            Button("import.duplicate.keepBoth") {
                model.resolveDuplicateChoice(.keepBoth)
            }
            Button("import.duplicate.replace", role: .destructive) {
                model.resolveDuplicateChoice(.replaceExisting)
            }
            Button("common.cancel", role: .cancel) {
                model.resolveDuplicateChoice(.cancel)
            }
        } message: {
            if let existing = model.duplicateChoice?.existingGame {
                Text(
                    String.localizedStringWithFormat(
                        String(localized: "import.duplicate.message"),
                        existing.title
                    )
                )
            }
        }
        .confirmationDialog(
            "game.delete.quick.title",
            isPresented: pendingDeletionBinding,
            titleVisibility: .visible
        ) {
            Button("game.delete.quick.confirm", role: .destructive) {
                guard let game = pendingDeletion else { return }
                pendingDeletion = nil
                Task {
                    libraryOperationFailed = !(await model.remove(game, policy: .preserveSaves))
                }
            }
            Button("common.cancel", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("game.delete.quick.message")
        }
        .alert("game.rename.title", isPresented: pendingRenameBinding) {
            TextField("game.rename.placeholder", text: $renameTitle)
            Button("common.cancel", role: .cancel) { pendingRename = nil }
            Button("common.save") {
                guard let game = pendingRename else { return }
                pendingRename = nil
                Task {
                    libraryOperationFailed = !(await model.rename(game, to: renameTitle))
                }
            }
            .disabled(renameTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("library.operation.error.title", isPresented: $libraryOperationFailed) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text("library.operation.error.message")
        }
        .task(id: model.games.map(\.id)) {
            var urls: [GameID: URL] = [:]
            for game in model.games {
                urls[game.id] = await model.artworkURL(for: game)
            }
            artworkURLs = urls
        }
    }

    private var emptyLibrary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                NightSky()
                    .frame(height: horizontalSizeClass == .regular ? 270 : 214)
                    .overlay(alignment: .bottomLeading) {
                        Text(verbatim: "Yume").font(.system(size: 42, weight: .bold, design: .rounded))
                            .foregroundStyle(.white).padding(20)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 26))
                VStack(alignment: .leading, spacing: 8) {
                    Text("library.welcome").font(.title2.bold())
                    Text("library.empty.message").foregroundStyle(.secondary)
                }
                Button { presentsFileImporter = true } label: {
                    Label("library.import.action", systemImage: "plus")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                VStack(alignment: .leading, spacing: 16) {
                    Label("RPG Maker XP · VX · VX Ace · MV · MZ", systemImage: "gamecontroller")
                    Label("Ren’Py · Kirikiri · ONScripter", systemImage: "text.book.closed")
                    Label("TyranoScript · Flash · Artemis", systemImage: "sparkles.tv")
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 640)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var shelfHeader: some View {
        if let game = featured {
            Button { Task { await model.launch(game) } } label: {
                GameArtworkView(game: game, artworkURL: artworkURLs[game.id])
                    .frame(height: horizontalSizeClass == .regular ? 238 : 184)
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                    }
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(LocalizedStringKey(game.lastPlayedAt == nil ? "library.newGame" : "library.recent"))
                                    .font(.caption.bold()).foregroundStyle(.mint)
                                Text(game.title).font(.title2.bold()).lineLimit(2)
                                Text(game.engine.displayName).font(.subheadline).opacity(0.85)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill").font(.title3)
                                .frame(width: 52, height: 52).foregroundStyle(.black).background(.mint, in: Circle())
                        }
                        .foregroundStyle(.white).padding(18)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
            }
            .buttonStyle(.plain)
            .accessibilityHint("game.play")
        }
        if engineIDs.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(nil, String(localized: "library.allGames"))
                    ForEach(engineIDs, id: \.self) { id in
                        if let game = model.games.first(where: { $0.engine.id.rawValue == id }) {
                            chip(id, game.engine.displayName)
                        }
                    }
                }.padding(.vertical, 3)
            }
        }
    }

    private func chip(_ id: String?, _ title: String) -> some View {
        Button { filterID = id } label: {
            Text(title).font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .foregroundStyle(filterID == id ? Color.white : Color.primary)
                .background(filterID == id ? Color.indigo : Color.secondary.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                shelfHeader
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: horizontalSizeClass == .regular ? 220 : 160), spacing: 14)],
                    spacing: 16
                ) {
                    ForEach(visibleGames) { game in
                        NavigationLink {
                            GameDetailView(game: game, model: model)
                        } label: {
                            GameGridItem(game: game, artworkURL: artworkURLs[game.id])
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            gameActions(for: game)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var list: some View {
        List {
            VStack(alignment: .leading, spacing: 12) { shelfHeader }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            ForEach(visibleGames) { game in
                NavigationLink {
                    GameDetailView(game: game, model: model)
                } label: {
                    GameListItem(game: game, artworkURL: artworkURLs[game.id])
                }
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        pendingDeletion = game
                    } label: {
                        Label("game.delete", systemImage: "trash")
                    }
                    .tint(.red)

                    Button {
                        beginRename(game)
                    } label: {
                        Label("game.rename", systemImage: "pencil")
                    }
                    .tint(.blue)
                }
                .contextMenu { gameActions(for: game) }
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func gameActions(for game: ImportedGame) -> some View {
        if game.compatibilityStatus.permitsLaunch {
            Button { Task { await model.launch(game) } } label: {
                Label("game.play", systemImage: "play.fill")
            }
        }
        Button {
            beginRename(game)
        } label: {
            Label("game.rename", systemImage: "pencil")
        }
        Button(role: .destructive) {
            pendingDeletion = game
        } label: {
            Label("game.delete", systemImage: "trash")
        }
    }

    private func beginRename(_ game: ImportedGame) {
        renameTitle = game.title
        pendingRename = game
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !model.recoveredTasks.isEmpty {
                NavigationLink {
                    ImportTaskCenterView(model: model)
                } label: {
                    Label("library.tasks", systemImage: "circle.dashed")
                }
            }

            Menu {
                Picker("library.sort.title", selection: $sort) {
                    ForEach(LibrarySort.allCases, id: \.self) { option in
                        Text(option.localizedKey).tag(option)
                    }
                }
            } label: {
                Label("library.sort.title", systemImage: "arrow.up.arrow.down")
            }

            Button {
                layout = layout == .grid ? .list : .grid
            } label: {
                Label(
                    layout == .grid ? "library.layout.list" : "library.layout.grid",
                    systemImage: layout == .grid ? "list.bullet" : "square.grid.2x2"
                )
            }

            Button {
                presentsFileImporter = true
            } label: {
                Label("library.import.action", systemImage: "plus")
            }
        }
    }

    private var importNoticeBinding: Binding<Bool> {
        Binding(
            get: { model.importNotice != nil },
            set: { if !$0 { model.dismissImportNotice() } }
        )
    }

    private var detectionChoiceBinding: Binding<Bool> {
        Binding(
            get: { model.detectionChoice != nil },
            set: { if !$0 { model.cancelDetectionChoice() } }
        )
    }

    private var duplicateChoiceBinding: Binding<Bool> {
        Binding(
            get: { model.duplicateChoice != nil },
            set: { if !$0, model.duplicateChoice != nil { model.resolveDuplicateChoice(.cancel) } }
        )
    }

    private var archivePasswordBinding: Binding<Bool> {
        Binding(
            get: { model.archivePasswordChoice != nil },
            set: { presented in
                if !presented, model.archivePasswordChoice != nil {
                    archivePassword = ""
                    model.cancelArchivePassword()
                }
            }
        )
    }

    private var pendingDeletionBinding: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
    }

    private var pendingRenameBinding: Binding<Bool> {
        Binding(
            get: { pendingRename != nil },
            set: { if !$0 { pendingRename = nil } }
        )
    }

    private var archivePasswordTitle: LocalizedStringKey {
        model.archivePasswordChoice?.isRetry == true
            ? "import.password.retry.title"
            : "import.password.title"
    }

    private var importAlertTitle: LocalizedStringKey {
        guard let notice = model.importNotice else { return "import.result.failure.title" }
        switch notice.kind {
        case .success: return "import.result.success.title"
        case .partialSuccess: return "import.result.partial.title"
        case .failure: return "import.result.failure.title"
        }
    }

    private var importAlertMessage: LocalizedStringKey {
        guard let notice = model.importNotice else { return "import.failure.unreadable" }
        switch notice.kind {
        case .success:
            return "import.result.success.message"
        case .partialSuccess(_, let failure), .failure(let failure):
            return failure.localizedKey
        }
    }
}

private struct CopyingGameSourcePicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.folder, .zip]
        if let sevenZip = UTType(filenameExtension: "7z") { types.append(sevenZip) }
        if let rar = UTType(filenameExtension: "rar") { types.append(rar) }
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: types,
            asCopy: true
        )
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = true
        return picker
    }

    func updateUIViewController(
        _ uiViewController: UIDocumentPickerViewController,
        context: Context
    ) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: CopyingGameSourcePicker

        init(parent: CopyingGameSourcePicker) {
            self.parent = parent
        }

        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]
        ) {
            if !urls.isEmpty { parent.onPick(urls) }
            parent.isPresented = false
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.isPresented = false
        }
    }
}

private struct DetectionChoiceView: View {
    let candidates: [ProbeResult]
    let choose: (ProbeResult) -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            List(Array(candidates.enumerated()), id: \.offset) { _, candidate in
                Button {
                    choose(candidate)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(candidate.engine.displayName)
                            .font(.headline)
                        Text(candidate.rootRelativePath.rawValue)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text(
                            String.localizedStringWithFormat(
                                String(localized: "import.ambiguity.confidence"),
                                Int64(candidate.confidence)
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("import.ambiguity.title")
            .safeAreaInset(edge: .bottom) {
                Text("import.ambiguity.message")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel", action: cancel)
                }
            }
        }
    }
}

private struct ImportProgressOverlay: View {
    let progress: GameImportProgress?

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text(progress?.localizedKey ?? "import.progress.validating")
                .font(.headline)
        }
        .padding(28)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(radius: 18)
        .accessibilityElement(children: .combine)
    }
}

private extension GameImportProgress {
    var localizedKey: LocalizedStringKey {
        switch self {
        case .validating: "import.progress.validating"
        case .budgeting: "import.progress.budgeting"
        case .copying: "import.progress.copying"
        case .detecting: "import.progress.detecting"
        case .committing: "import.progress.committing"
        }
    }
}

private extension AppModel.ImportNotice.Failure {
    var localizedKey: LocalizedStringKey {
        switch self {
        case .archiveNotAvailable: "import.failure.archiveNotAvailable"
        case .encryptedArchive: "import.failure.encryptedArchive"
        case .unsupportedArchive: "import.failure.unsupportedArchive"
        case .encryptedRAR: "import.failure.encryptedRAR"
        case .unsafeArchive: "import.failure.unsafeArchive"
        case .insufficientStorage: "import.failure.insufficientStorage"
        case .noSupportedGame: "import.failure.noSupportedGame"
        case .ambiguous: "import.failure.ambiguous"
        case .unsupported: "import.failure.unsupported"
        case .unsupportedNativeComponent: "import.failure.nativeComponent"
        case .invalidEngineArchive: "import.failure.invalidEngineArchive"
        case .unreadableEngineArchive: "import.failure.unreadableEngineArchive"
        case .runtimeUnavailable: "import.failure.runtimeUnavailable"
        case .duplicate: "import.failure.duplicate"
        case .unreadable: "import.failure.unreadable"
        }
    }
}

private extension LibrarySort {
    var localizedKey: LocalizedStringKey {
        switch self {
        case .recentlyPlayed: "library.sort.recentlyPlayed"
        case .title: "library.sort.name"
        case .recentlyImported: "library.sort.recentlyImported"
        case .size: "library.sort.size"
        }
    }
}
