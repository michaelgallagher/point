#if DEBUG
import AppKit
import IndexKit
import UniformTypeIdentifiers
import EditorKit
import SwiftUI
import VaultKit

/// Debug builds only: `-PointSnapshots <folder>` opens a few notes in tabs, then saves
/// pictures of the window in a few states (a start page, a note, a new note), so the layout
/// can be checked without anyone at the screen. Add `-showsNoteList NO` to start with the
/// sidebar hidden.
@MainActor
enum DebugSnapshots {
    static func runIfAsked(for model: VaultModel) {
        scrollNoteIfAsked(for: model)
        unfoldListBlockIfAsked(for: model)
        editListBlockIfAsked(for: model)
        scrollTestIfAsked(for: model)
        typeTestIfAsked(for: model)
        markerClickTestIfAsked(for: model)
        focusFieldIfAsked(for: model)
        clickBackIfAsked(for: model)
        clickTreeIfAsked(for: model)
        cycleSidebarIfAsked(for: model)
        closeSplitIfAsked(for: model)
        openSplitIfAsked(for: model)
        probeCursorIfAsked(for: model)
        conflictIfAsked(for: model)
        movedElsewhereIfAsked(for: model)
        renameOpenIfAsked(for: model)
        moveManyIfAsked(for: model)
        readerAddIfAsked()
        // `-PointReaderMarkRead <id>`: Mark read on that note, as at the end of a clip.
        if let id = UserDefaults.standard.string(forKey: "PointReaderMarkRead") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                Trace.mark("mark read test: label \(model.markReadLabel(id) ?? "none")")
                model.markReadAndFile(id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Trace.mark("mark read test: label after \(model.markReadLabel(id) ?? "none")") }
            }
        }
        trashOpenIfAsked(for: model)
        // `-PointToggleFolder <path>`: unfolds the folder in the sidebar, then folds it again.
        if let path = UserDefaults.standard.string(forKey: "PointToggleFolder") {
            for (i, open) in [true, false, true].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(i)) {
                    var folders = Set((UserDefaults.standard.string(forKey: "expandedSidebarFolders") ?? "").split(separator: "\n").map(String.init))
                    if open { folders.insert(path) } else { folders.remove(path) }
                    UserDefaults.standard.set(folders.sorted().joined(separator: "\n"), forKey: "expandedSidebarFolders")
                    Trace.mark("toggle folder: \(open ? "unfolded" : "folded") \(path)")
                }
            }
        }
        // `-PointOpenNote <note ID>`: opens that note, after the vault's loaded (with
        // `-PointWindowSnapshot`, to picture it).
        if let id = UserDefaults.standard.string(forKey: "PointOpenNote") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { model.selection = id }
        }
        // `-PointOpenNoteLater <note ID>`: then that one, in the same tab (moving from note to
        // note: with `-PointTrace`, whether the reader's notes panel stays open on the way).
        if let id = UserDefaults.standard.string(forKey: "PointOpenNoteLater") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                Trace.mark("open note later: \(id)")
                model.selection = id
            }
        }
        safetyIfAsked(for: model)
        leftNoteIfAsked(for: model)
        shortcutTestIfAsked(for: model)
        tabTestIfAsked(for: model)
        tabTimingIfAsked(for: model)
        tabBarIfAsked(for: model)
        scanIfAsked(for: model)
        #if DEBUG
        ScrollFeel.runIfAsked(for: model)
        ScrollTrace.startIfAsked()
        #endif
        // `-PointOpenSettings YES`: opens Settings (at `-settingsPage`), for checking it.
        if UserDefaults.standard.bool(forKey: "PointOpenSettings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                // As the app menu's Settings item does.
                if let menu = NSApp.mainMenu?.items.first?.submenu,
                   let index = menu.items.firstIndex(where: { $0.title.hasPrefix("Settings") }) {
                    menu.performActionForItem(at: index)
                }
            }
            // With `-PointWindowSnapshot`, the picture is of Settings.
            if let path = UserDefaults.standard.string(forKey: "PointWindowSnapshot") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    Trace.mark("settings test: windows \(NSApp.windows.map { "\($0.title) \($0.frame) \($0.isVisible)" })")
                    save(NSApp.windows.first { $0 !== model.window && $0.isVisible && $0.contentView != nil && $0.frame.width > 600 },
                         to: URL(fileURLWithPath: path))
                    NSApp.terminate(nil)
                }
            }
            return
        }
        if let path = UserDefaults.standard.string(forKey: "PointWindowSnapshot") {
            // `-PointWindowSnapshot <file.png>`: a picture of the window, drawn by the app (so
            // it works with the screen locked), after `-PointSnapshotDelay` seconds (5); then quits.
            let delay = UserDefaults.standard.double(forKey: "PointSnapshotDelay")
            DispatchQueue.main.asyncAfter(deadline: .now() + (delay > 0 ? delay : 5)) {
                save(model.window, to: URL(fileURLWithPath: path))
                NSApp.terminate(nil)
            }
        }
        if let line = UserDefaults.standard.string(forKey: "PointUntitledTest") {
            // `-PointUntitledTest "first line"`: makes a note, types the line, then goes to a
            // note open in another tab, as a click in the list does.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                model.createNote()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    guard let id = model.selection else { return }
                    NotificationCenter.default.post(name: .pointInsertText, object: model, userInfo: ["text": line, "noteID": id])
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        let other = model.panes.flatMap(\.tabs).compactMap(\.noteID).first { $0 != id }
                        Trace.mark("untitled test: \(id) → \(other ?? "none")")
                        if let other { model.selectFromList(other) }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            Trace.mark("untitled test: tabs now \(model.panes.flatMap(\.tabs).compactMap(\.noteID))")
                        }
                    }
                }
            }
        }
        if UserDefaults.standard.bool(forKey: "PointFolderRenameTest") {
            // `-PointFolderRenameTest YES`: in a vault with `Zz rename test/Plan.md` and Links.md
            // (linking to it by path), renames that folder with the note in it open and being
            // written, and says how long the app was held. (An odd name, as which folders are
            // unfolded is kept for every vault.)
            Task { @MainActor in
                func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
                func check(_ name: String, _ passed: Bool, _ detail: String = "") { Trace.mark("folder rename: \(passed ? "pass" : "FAIL") \(name) \(passed ? "" : detail)") }
                @MainActor func text(_ id: String) -> String { (try? String(contentsOf: model.root!.appendingPathComponent(id), encoding: .utf8)) ?? "(no file)" }
                await wait(4)
                let count = model.notes.count
                model.selection = "Zz rename test/Plan.md"
                model.browse(.folder("Zz rename test"))
                model.togglePin(.folder("Zz rename test"))
                await wait(1.5)
                NotificationCenter.default.post(name: .pointInsertText, object: model, userInfo: ["text": "Typed before ", "noteID": "Zz rename test/Plan.md"])
                let start = Date()
                model.renameFolder("Zz rename test", to: "Zz renamed test")
                Trace.mark("folder rename: held for \(Int(Date().timeIntervalSince(start) * 1000)) ms, with \(count) notes")
                check("the open note follows", model.selection == "Zz renamed test/Plan.md", model.selection ?? "none")
                check("the place follows", model.place == .folder("Zz renamed test"), model.place.key)
                check("the pin follows", model.isPinned(.folder("Zz renamed test")) && !model.isPinned(.folder("Zz rename test")))
                await wait(1)
                NotificationCenter.default.post(name: .pointInsertText, object: model, userInfo: ["text": "Typed after ", "noteID": "Zz renamed test/Plan.md"])
                await wait(12)
                let plan = text("Zz renamed test/Plan.md")
                check("what was typed is kept", plan.contains("Typed before") && plan.contains("Typed after"), plan)
                check("links follow", text("Links.md").contains("[[Zz renamed test/Plan]]"), text("Links.md"))
                check("nothing's left behind", !FileManager.default.fileExists(atPath: model.root!.appendingPathComponent("Zz rename test").path))
                check("every note's still listed", model.notes.count == count && !model.notes.contains { $0.id.hasPrefix("Zz rename test/") }, "\(model.notes.count)")
                model.togglePin(.folder("Zz renamed test"))
                Trace.mark("folder rename: done")
            }
        }
        if UserDefaults.standard.bool(forKey: "PointFolderTemplateTest") {
            // `-PointFolderTemplateTest YES`: in a vault with Other.md, a Card template (with a
            // `made:` property), a type Meeting, and folders Work (starting notes from Card),
            // Work/Inside and Plain, makes notes in each and leaves them, some as they started.
            Task { @MainActor in
                func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
                func check(_ name: String, _ passed: Bool, _ detail: String = "") { Trace.mark("folder template: \(passed ? "pass" : "FAIL") \(name) \(passed ? "" : detail)") }
                @MainActor func files(_ folder: String) -> Set<String> {
                    Set((try? FileManager.default.contentsOfDirectory(atPath: model.root!.appendingPathComponent(folder).path)) ?? []).filter { $0.hasSuffix(".md") }
                }
                @MainActor func text(_ id: String?) -> String { id.flatMap { try? String(contentsOf: model.root!.appendingPathComponent($0), encoding: .utf8) } ?? "(no file)" }
                @MainActor func leave() async { if let id = model.selection { model.closeTab(of: id) }; await wait(1) }
                await wait(3)
                model.selection = "Other.md" // A tab to be left with.
                for folder in ["Work", "Work/Inside", "Plain"] {
                    model.createNote(inFolder: folder)
                    await wait(1)
                    let id = model.selection, start = text(id)
                    check("\(folder) starts as it should", folder == "Plain" ? start.isEmpty : start.contains("made: 2") && !start.contains("{{"), start)
                    await leave()
                    check("\(folder) left untouched, tidied away", !FileManager.default.fileExists(atPath: model.root!.appendingPathComponent(id ?? "").path) && model.note(id ?? "") == nil)
                }
                var before = files("Work")
                model.createNote(inFolder: "Work")
                await wait(1)
                if let id = model.selection { NotificationCenter.default.post(name: .pointInsertText, object: model, userInfo: ["text": "Real words", "noteID": id]) }
                await wait(0.3)
                await leave()
                var new = files("Work").subtracting(before)
                check("typed in, kept", new.count == 1 && text("Work/" + (new.first ?? "")).contains("Real words"), "\(new)")
                Trace.mark("folder template: \(new) is \(text("Work/" + (new.first ?? "")).debugDescription)")
                before = files("Work")
                model.createNote(inFolder: "Work")
                await wait(1)
                if let id = model.selection { EditorSession.editing(id)?.setProperty("tags", to: ["garden"], isList: true) }
                await leave()
                new = files("Work").subtracting(before)
                check("only a property changed, kept", new.count == 1 && text("Work/" + (new.first ?? "")).contains("garden"), "\(new)")
                before = files("Work")
                model.createNote(titled: "Given a title", inFolder: "Work")
                await wait(1)
                await leave()
                new = files("Work").subtracting(before)
                check("titled, kept", new == ["Given a title.md"] && !text("Work/Given a title.md").contains("title:"), "\(new)")
                Trace.mark("folder template: \(new) is \(text("Work/" + (new.first ?? "")).debugDescription)")
                if let kind = model.store.kinds.kind(named: "Meeting") {
                    model.createNote(kind: kind)
                    await wait(1)
                    let id = model.selection
                    check("a type's own template wins", text(id).contains("people:") && !text(id).contains("made:"), text(id))
                    await leave()
                }
                model.store.setTemplate("Gone", ofFolder: "Work")
                model.createNote(inFolder: "Work")
                await wait(1)
                check("template gone, blank", text(model.selection).isEmpty, text(model.selection))
                await leave()
                model.store.setTemplate("Card", ofFolder: "Work")
                Trace.mark("folder template: done")
            }
        }
        if let spec = UserDefaults.standard.string(forKey: "PointRetitle"), let bar = spec.firstIndex(of: "|") {
            // `-PointRetitle "note.md|New title"`: renames the note, as its title field does.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                guard let note = model.note(String(spec[..<bar])) else { return Trace.mark("retitle: no note") }
                model.rename(note, to: String(spec[spec.index(after: bar)...]))
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    Trace.mark("retitle: notes now \(model.notes.map { "\($0.id)=\($0.title)" })")
                    NSApp.terminate(nil)
                }
            }
        }
        if let id = UserDefaults.standard.string(forKey: "PointTypeTiming") {
            // `-PointTypeTiming <note ID>`: types 30 letters at the note's middle, each with its
            // layout and the views over the text brought up to date, and notes the slowest.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                model.selection = id
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    guard let content = model.window?.contentView,
                          let view = scrollViews(in: content).lazy.compactMap({ $0.documentView as? MarkdownTextView }).first,
                          let layoutManager = view.layoutManager, let container = view.textContainer else { return Trace.mark("type timing: no editor") }
                    view.setSelectedRange(NSRange(location: (view.string as NSString).length / 2, length: 0))
                    var times: [Double] = []
                    for _ in 0..<30 {
                        let start = DispatchTime.now().uptimeNanoseconds
                        view.insertText("a", replacementRange: view.selectedRange())
                        layoutManager.ensureLayout(for: container)
                        RunLoop.main.run(until: Date()) // The views over the text, brought up to date.
                        view.displayIfNeeded()
                        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                    }
                    let sorted = times.sorted()
                    Trace.mark(String(format: "type timing: median %.2f ms, slowest %.2f ms, %d image views", sorted[15], sorted.last!, view.subviews.count))
                    NSApp.terminate(nil)
                }
            }
        }
        if let spec = UserDefaults.standard.string(forKey: "PointFollowLink"), let bar = spec.firstIndex(of: "|") {
            // `-PointFollowLink "note.md|target"`: follows a wikilink in that note, as a click does.
            let id = String(spec[..<bar]), target = String(spec[spec.index(after: bar)...])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                let before = model.notes.count
                model.selection = id
                model.open(.note(target), from: id, inPane: model.panes[model.activePane].id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    Trace.mark("follow link: tab shows \(model.selection ?? "nothing"), notes \(before) → \(model.notes.count)")
                    NSApp.terminate(nil)
                }
            }
        }
        if let path = UserDefaults.standard.string(forKey: "PointOpenImage") {
            // `-PointOpenImage <path>`: opens the image at that path from the vault's root in the tab.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                Trace.mark("open image: \(model.store.image(path) == nil ? "not found" : "found")")
                model.selection = path
                // With `-PointRenameImageTo <name>`: renames it, as the viewer's Rename does.
                if let name = UserDefaults.standard.string(forKey: "PointRenameImageTo"), let image = model.store.image(path) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        let renamed = model.store.renameImage(image, to: name)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            Trace.mark("rename image: now \(renamed?.path ?? "not renamed"), tab shows \(model.selection ?? "nothing")")
                            NSApp.terminate(nil)
                        }
                    }
                }
            }
        }
        if UserDefaults.standard.bool(forKey: "PointUnusedImages") {
            // `-PointUnusedImages YES`: notes the images no note shows, once the index is up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                Task {
                    let unused = await model.store.unusedImages()
                    Trace.mark("unused images: \(unused.map(\.path)) of \(model.store.images.map(\.path).sorted())")
                    NSApp.terminate(nil)
                }
            }
        }
        if let spec = UserDefaults.standard.string(forKey: "PointImagePaste"), let bar = spec.firstIndex(of: "|") {
            // `-PointImagePaste "note.md|image file"`: puts the image into the note at its end, as
            // pasting it would (without touching the pasteboard), then saves.
            let id = String(spec[..<bar]), file = URL(fileURLWithPath: String(spec[spec.index(after: bar)...]))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                model.selection = id
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    guard let content = model.window?.contentView,
                          let view = scrollViews(in: content).lazy.compactMap({ $0.documentView as? MarkdownTextView }).first,
                          let data = try? Data(contentsOf: file) else { return Trace.mark("image paste: no editor or image") }
                    view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
                    let pasted = view.insertImages([(data, UTType(filenameExtension: file.pathExtension))])
                    Trace.mark("image paste: \(pasted ? "pasted" : "not pasted")")
                    NotificationCenter.default.post(name: .pointSaveNow, object: nil)
                }
            }
        }
        if let spec = UserDefaults.standard.string(forKey: "PointWebImages") {
            // `-PointWebImages "note.md[|type][|undo]"`: Save Web Images to Vault on the note, as
            // the menu does; with `type`, types at its start while they download; with `undo`,
            // undoes once it's done (which should take the whole change back). Then saves.
            let parts = spec.split(separator: "|").map(String.init)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                model.selection = parts[0]
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    guard let note = model.selectedNote, let session = EditorSession.editing(note.id),
                          let view = session.debugTextView else { return Trace.mark("web images: no editor") }
                    let offered = WebImageNotes.shared.canSave(note.id)
                    Trace.mark("web images: offered \(offered)")
                    model.store.saveWebImages(in: note)
                    let started = WebImageNotes.shared.saving.contains(note.id)
                    Trace.mark("web images: started, saving \(started)")
                    if parts.contains("type") {
                        view.setSelectedRange(NSRange(location: 0, length: 0))
                        view.insertText("Typed while downloading. ", replacementRange: view.selectedRange())
                        Trace.mark("web images: typed")
                    }
                    @MainActor func whenDone() {
                        guard !WebImageNotes.shared.saving.contains(note.id) else {
                            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: whenDone)
                        }
                        if parts.contains("undo") {
                            view.undoManager?.undo()
                            Trace.mark("web images: undone")
                        }
                        NotificationCenter.default.post(name: .pointSaveNow, object: nil)
                        let offered = WebImageNotes.shared.canSave(note.id)
                        Trace.mark("web images: saved note, offered \(offered)")
                    }
                    whenDone()
                }
            }
        }
        if UserDefaults.standard.bool(forKey: "PointNewNote") {
            // `-PointNewNote YES`: makes a new note (as ⌘N does), three seconds in.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                Trace.mark("new note")
                model.createNote()
            }
        }
        if let which = UserDefaults.standard.string(forKey: "PointTemplateSheet") {
            // `-PointTemplateSheet apply|new`: shows the template sheet, for checking it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if which == "new" { model.isCreatingFromTemplate = true } else { model.applyTemplateInPalette() }
            }
        }
        if let name = UserDefaults.standard.string(forKey: "PointTemplateTest") {
            // `-PointTemplateTest <template name>`: applies that template to the note open,
            // then starts a note from it, named "From <name>".
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                guard let template = model.templates.first(where: { $0.name == name }) else { return Trace.mark("template test: no template \(name)") }
                model.applyTemplate(at: template.url)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    if UserDefaults.standard.bool(forKey: "PointTemplateUndo") {
                        // With `-PointTemplateUndo YES`: one undo instead, which should take it all back.
                        model.window?.firstResponder?.undoManager?.undo()
                    } else {
                        model.createNote(fromTemplate: template.url, titled: "From \(name)")
                    }
                }
            }
        }
        if let key = UserDefaults.standard.string(forKey: "PointNewList"), let path = UserDefaults.standard.string(forKey: "PointSheetSnapshot") {
            // `-PointNewList <place key>|current` with `-PointSheetSnapshot <file.png>`: makes a list
            // (of that place, as the sidebar's menu does, or of the place browsed, as ⌃⌘N does),
            // then saves a picture of the filters it opens with; then quits.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { model.createList(of: SidebarPlace(key: key)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) {
                Trace.mark("new list: \(model.selection ?? "none"), sheet \(model.window?.attachedSheet != nil)")
                save(model.window?.attachedSheet ?? NSApp.windows.first { "\(type(of: $0))".contains("Sheet") }, to: URL(fileURLWithPath: path))
                NSApp.terminate(nil)
            }
        }
        if let spec = UserDefaults.standard.string(forKey: "PointListSheet"), let bar = spec.firstIndex(of: "|"),
           let path = UserDefaults.standard.string(forKey: "PointSheetSnapshot") {
            // `-PointListSheet "note id|new"` (or `|condition:1`) with `-PointSheetSnapshot <file.png>`:
            // opens a list, then its filter window, and saves a picture of the window; then quits.
            let id = String(spec[..<bar]), target = String(spec[spec.index(after: bar)...])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { model.selection = id }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
                NotificationCenter.default.post(name: .pointOpenListFilter, object: nil, userInfo: ["target": target])
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
                Trace.mark("list sheet: attached \(model.window?.attachedSheet != nil), windows \(NSApp.windows.map { "\(type(of: $0)) \($0.frame.size)" })")
                save(model.window?.attachedSheet ?? NSApp.windows.first { "\(type(of: $0))".contains("Sheet") }, to: URL(fileURLWithPath: path))
                NSApp.terminate(nil)
            }
        }
        if let spec = UserDefaults.standard.string(forKey: "PointListTest") {
            // `-PointListTest "note id"`: opens a list and changes it as its menus do, in steps,
            // tracing the note's properties after each; then undoes them all.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                model.selection = spec
                guard let note = model.note(spec) else { return }
                func list() -> ListDefinition? {
                    (try? NoteReader.read(contentsOf: note.url)).flatMap { ListDefinition(frontmatter: Frontmatter.parse($0)) }
                }
                let steps: [(String, (inout ListDefinition) -> Void)] = [
                    ("add condition", { $0.conditions.append(ListCondition("rating", .greater, "3")) }),
                    ("match any", { $0.matchesAny = true }),
                    ("remove folder and tags", { $0.folders = []; $0.tags = [] }),
                    ("sort by title", { $0.sort = [NoteQuery.Sort(.field(.title))] }),
                    ("remove columns", { $0.columns = [] }),
                    ("remove all conditions", { $0.conditions = []; $0.matchesAny = false }),
                    ("add folder", { $0.folders = ["Elsewhere"] }),
                ]
                for (index, step) in steps.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(index) * 2.5) {
                        guard var current = list() else { return Trace.mark("list test: not a list before \(step.0)") }
                        step.1(&current)
                        NotificationCenter.default.post(name: .pointWriteList, object: nil, userInfo: ["noteID": spec, "list": current])
                        NotificationCenter.default.post(name: .pointSaveNow, object: nil)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            let text = (try? NoteReader.read(contentsOf: note.url)) ?? ""
                            Trace.mark("list test: \(step.0)\n\(Frontmatter.parse(text).map { (text as NSString).substring(with: $0.range) } ?? "none")")
                        }
                    }
                }
            }
        }
        if let spec = UserDefaults.standard.string(forKey: "PointRevealAt"), let bar = spec.firstIndex(of: "|") {
            // `-PointRevealAt "note id|text"`: opens the note at the first place the text is.
            let id = String(spec[..<bar]), target = String(spec[spec.index(after: bar)...])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                guard let note = model.note(id), let text = try? NoteReader.read(contentsOf: note.url) else { return }
                model.open(id, revealing: (text as NSString).range(of: target))
            }
        }
        if let key = UserDefaults.standard.string(forKey: "PointBrowse"), let place = SidebarPlace(key: key) {
            // `-PointBrowse <place key>`: shows that place in the sidebar.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.browse(place) }
            // With `-PointTrace`, the rows the sidebar shows there, as text (pictures the app
            // draws of itself leave out the sidebar's table), once the index has answered.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                for row in model.sidebarRows(collapsed: [], content: .places) {
                    switch row {
                    case .header(let section): Trace.mark("row: [\(section.title)]")
                    case .place(let place, let depth, _):
                        Trace.mark("row: \(String(repeating: "  ", count: depth))\(model.symbol(for: place)) \(place.title) \(model.noteCount(of: place))")
                    case .note(let id): Trace.mark("row: note \(id)")
                    case .divider: Trace.mark("row: ---")
                    default: Trace.mark("row: \(row)")
                    }
                }
            }
        }
        // `-PointPlaceSteps "browse folder:Blog|pick status=draft|choices status|save Drafts|new"`:
        // each in turn, 1.5 seconds apart, tracing how long the main thread was held, the
        // filters offered, how many notes show and the sidebar's list.
        if let spec = UserDefaults.standard.string(forKey: "PointPlaceSteps") {
            for (step, action) in spec.split(separator: "|").map(String.init).enumerated() {
                let words = action.split(separator: " ", maxSplits: 1).map(String.init)
                let rest = words.count > 1 ? words[1] : ""
                DispatchQueue.main.asyncAfter(deadline: .now() + 5 + Double(step) * 1.5) {
                    let start = Date()
                    DispatchQueue.main.async { DispatchQueue.main.async {
                        Trace.mark("step \(action) held \(String(format: "%.1f", Date().timeIntervalSince(start) * 1000)) ms")
                    } }
                    switch words[0] {
                    case "browse": if let place = SidebarPlace(key: rest) { model.browse(place) }
                    case "pick":
                        let parts = rest.split(separator: "=", maxSplits: 1).map(String.init)
                        model.pick(parts.count > 1 ? parts[1] : nil, of: parts[0], adding: false)
                    case "add": // `add topics=Housing`, and `all topics` (or back to any), as the pop-out does.
                        let parts = rest.split(separator: "=", maxSplits: 1).map(String.init)
                        model.pick(parts[1], of: parts[0], adding: true)
                    case "all": model.setMatchesAll(!model.matchesAll(of: rest), of: rest)
                    case "values": NotificationCenter.default.post(name: .init("PointDebugValues"), object: rest) // Opens a filter's pop-out.
                    case "clear": model.clearAllFilters()
                    case "focus": model.focusSearch()
                    case "filters":
                        Trace.mark("filters: shown \(model.listCount.shown ?? -1), terms \(model.filterTokens), text “\(model.noteFilter)”")
                        Trace.mark("filters: typing \(model.window?.firstResponder is NSText), can clear \(model.canClearFilters), save \(model.canSaveFilter), suggests \(model.filterSuggestions().map(\.label))")
                    case "unread": model.toggleOnlyUnread()
                    case "type": model.noteFilter = rest
                    case "return": model.takeTypedTerms(finished: true); model.filterTools.openTopNote?() // As Return in the search field.
                    case "turn": if let term = model.filterTokens.last { model.filterTokens[model.filterTokens.count - 1] = FilterText.toggled(term) }
                    case "choices":
                        Task {
                            let asked = Date()
                            let found = await model.choices(of: rest)
                            Trace.mark("choices of \(rest) in \(Int(Date().timeIntervalSince(asked) * 1000)) ms: \(found?.values.prefix(8).map { "\($0.value) \($0.count)" }.joined(separator: ", ") ?? "none"); without \(found?.without ?? -1)\(found?.nestedCounts.map { "; nested " + $0.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \($0.value)" }.joined(separator: ", ") } ?? "")")
                        }
                    case "save":
                        if let saving = model.savingPlace { model.saveFilter(named: rest, folder: saving.folder, atTop: false, terms: saving.terms + model.termsToSave) }
                    case "savetop":
                        if let saving = model.savingPlace { model.saveFilter(named: rest, folder: saving.folder, atTop: true, terms: saving.terms + model.termsToSave) }
                    case "opensaved": if let saved = model.store.sidebar.filters.first(where: { $0.name == rest }) { model.browse(.saved(saved.id)) }
                    case "update": model.updateSavedFilter()
                    case "sheet": model.saveFilterAs()
                    case "new": model.createNote()
                    default: debugNoteStep(words[0], rest, model: model)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 6.3 + Double(step) * 1.5) {
                    let start = Date()
                    let rows = model.sidebarRows(collapsed: [], content: .notes)
                    let took = Date().timeIntervalSince(start) * 1000
                    Trace.mark("after \(action): \(model.title(for: model.place)), offers [\(model.offeredFilters.joined(separator: ", "))], reading \(model.tracksReading(model.place)), terms \(model.filterTokens), \(rows.compactMap(\.noteID).count) notes (label \(model.listCountLabel(shown: rows.compactMap(\.noteID).count))), can save \(model.canSaveFilter), rows in \(String(format: "%.1f", took)) ms")
                    if step == 0 || words[0].hasPrefix("save") {
                        let expanded = Set((UserDefaults.standard.string(forKey: "expandedSidebarFolders") ?? "").split(separator: "\n").map(String.init))
                        for case .place(let place, let depth, _) in model.sidebarRows(collapsed: [], expanded: expanded, content: .places) {
                            Trace.mark("  sidebar: \(String(repeating: "  ", count: depth))\(model.title(for: place)) \(model.store.sidebarCount(of: place)) (\(model.symbol(for: place)))")
                        }
                    }
                }
            }
        }
        // `-PointFilters "#work|status:draft|is:unread"`: types each in the filter field in turn,
        // a second apart (so the index answers), and traces the notes left and how long the
        // rows took; the last stays typed.
        if let spec = UserDefaults.standard.string(forKey: "PointFilters") {
            for (step, text) in spec.split(separator: "|").map(String.init).enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4 + Double(step) * 1.2) { model.noteFilter = text }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.8 + Double(step) * 1.2) {
                    var took = Double.infinity
                    var rows: [SidebarRow] = []
                    for _ in 0..<3 {
                        let start = Date()
                        rows = model.sidebarRows(collapsed: [], content: .notes)
                        took = min(took, Date().timeIntervalSince(start) * 1000)
                    }
                    let titles = rows.compactMap { row -> String? in
                        if case .note(let id) = row { return model.note(id)?.title }
                        return nil
                    }
                    let suggestStart = Date()
                    let suggested = model.filterSuggestions()
                    Trace.mark("suggest \"\(text)\" in \(String(format: "%.1f", Date().timeIntervalSince(suggestStart) * 1000)) ms: \(suggested.map(\.label).joined(separator: ", "))")
                    Trace.mark("filter \"\(text)\": words \"\(model.filterText.words)\" terms \(model.filterText.filters.count) unread \(String(describing: model.filterText.unread)) index \(model.filterMatches.map { String($0.count) } ?? "-"); \(titles.count) notes in \(String(format: "%.1f", took)) ms: \(titles.prefix(12).joined(separator: ", "))")
                }
            }
        }
        // `-PointFilterKeys "focus|text:topics:pla|down|return|backspace|escape"`: steps through
        // the filter field as typed, a second apart (⇧⌘F's focus, text set, keys sent to this
        // window), tracing the tokens, the text and the suggestions after each.
        if let spec = UserDefaults.standard.string(forKey: "PointFilterKeys") {
            let keys: [String: (String, UInt16)] = ["down": ("\u{F701}", 125), "up": ("\u{F700}", 126), "return": ("\r", 36),
                                                    "escape": ("\u{1b}", 53), "backspace": ("\u{7f}", 51),
                                                    "tab": ("\t", 48)]
            for (step, action) in spec.split(separator: "|").map(String.init).enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4 + Double(step)) {
                    // How long the change and the redraw it causes hold the main thread: until
                    // the run loop comes round twice (the views update between).
                    let start = Date()
                    DispatchQueue.main.async { DispatchQueue.main.async {
                        Trace.mark("keys \(action) took \(String(format: "%.1f", Date().timeIntervalSince(start) * 1000)) ms")
                    } }
                    if action == "focus" {
                        model.focusSearch()
                    } else if action == "tools" {
                        model.setFilterTools(shown: !model.showsFilterTools)
                    } else if action.hasPrefix("browse:") {
                        if let place = SidebarPlace(key: String(action.dropFirst(7))) { model.browse(place) }
                    } else if action == "unread" {
                        model.toggleOnlyUnread()
                    } else if action == "scroll" {
                        // The notes list: the scroll view holding the longest table.
                        @MainActor func scrollViews(in view: NSView) -> [NSScrollView] {
                            (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(scrollViews)
                        }
                        let views = NSApp.windows.compactMap(\.contentView).flatMap(scrollViews).filter { $0.documentView is NSTableView }
                        if let list = views.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) {
                            list.contentView.scroll(to: NSPoint(x: 0, y: 1200))
                            list.reflectScrolledClipView(list.contentView)
                        }
                    } else if action.hasPrefix("click:") || action.hasPrefix("popclick:") {
                        // `click:220,88` in the window, or `popclick:` in the pop-out, from its top left.
                        let at = action.drop { $0 != ":" }.dropFirst().split(separator: ",").compactMap { Double($0) }
                        let isPopout = action.hasPrefix("pop")
                        if at.count == 2, let window = isPopout ? NSApp.windows.first(where: { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) : model.window {
                            let point = NSPoint(x: at[0], y: window.frame.height - at[1])
                            let number = window.windowNumber
                            func event(_ type: NSEvent.EventType) -> NSEvent? {
                                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                            }
                            // The release first in the queue: the press is tracked until it comes.
                            if let down = event(.leftMouseDown), let up = event(.leftMouseUp) {
                                NSApp.postEvent(down, atStart: false)
                                NSApp.postEvent(up, atStart: false)
                            }
                        }
                    } else if action.hasPrefix("popkey:"), let window = NSApp.windows.first(where: { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) {
                        // `popkey:down`, `popkey:return`, `popkey:cmd-return`, in the pop-out.
                        let name = action.dropFirst(7), isCommand = name.hasPrefix("cmd-")
                        if let (characters, code) = keys[String(isCommand ? name.dropFirst(4) : name)],
                           let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: isCommand ? .command : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, characters: characters,
                                                        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                            window.sendEvent(event)
                        }
                    } else if action.hasPrefix("go:") {
                        // Typed and Return at once, before the index can answer.
                        model.noteFilter = String(action.dropFirst(3))
                        model.filterTools.openTopNote?()
                    } else if action.hasPrefix("text:") {
                        model.noteFilter = String(action.dropFirst(5))
                    } else if let (characters, code) = keys[action], let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 600 }),
                              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                        NSApp.sendEvent(event)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        Trace.mark("keys \(action): popout \(NSApp.windows.contains { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) typing \(model.filterTools.isTyping) keyboard \(model.window?.firstResponder.map { String(describing: type(of: $0)) } ?? "-") choosing \(model.isChoosingFilter) tools \(model.showsFilterTools) offered \(model.offeredFilters) tokens \(model.filterTokens) text \"\(model.noteFilter)\" unread \(model.showsOnlyUnread) suggested \(model.filterSuggestions().map(\.label).prefix(4)) selection \(model.selection ?? "-")")
                    }
                }
            }
        }
        // `-PointFilterMenu YES`: traces the filter button's menu, once the notes are in.
        if UserDefaults.standard.bool(forKey: "PointFilterMenu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { _ = model.filterFacets }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                func trace(_ menu: NSMenu, depth: Int) {
                    for item in menu.items.prefix(8) {
                        let mark = item.state == .on ? "✓ " : item.state == .mixed ? "– " : ""
                        Trace.mark("menu: " + String(repeating: "  ", count: depth) + (item.isSeparatorItem ? "---" : mark + item.title))
                        if let sub = item.submenu { trace(sub, depth: depth + 1) }
                    }
                }
                trace(FilterMenu.menu(for: model), depth: 0)
            }
        }
        // `-PointRenameTest "tag:work|job"` (or `property:name|new`, `value:name|value|new`): renames
        // across the vault, traces each note's text, undoes, and traces them again.
        if let spec = UserDefaults.standard.string(forKey: "PointRenameTest") {
            let parts = spec.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let kind = parts[0].split(separator: ":", maxSplits: 1).map(String.init)
            let rename: VaultStore.VaultRename? = switch kind.first {
            case "tag": .tag(kind[1])
            case "property": .property(kind[1])
            case "value": .value(property: kind[1], value: parts[1])
            default: nil
            }
            func dump(_ label: String) {
                for note in model.notes.sorted(by: { $0.id < $1.id }) {
                    let text = (try? NoteReader.read(contentsOf: note.url)) ?? "?"
                    Trace.mark("\(label) \(note.id): \(text.replacingOccurrences(of: "\n", with: "⏎"))")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                guard let rename, let new = parts.last else { return }
                model.store.rename(rename, to: new)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    dump("after")
                    Trace.mark("notice: \(model.store.vaultChangeNotice?.text ?? "none")")
                    model.store.undoLastVaultChange()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        dump("undone")
                        Trace.mark("notice: \(model.store.vaultChangeNotice?.text ?? "none")")
                        NSApp.terminate(nil)
                    }
                }
            }
        }
        trashIfAsked(for: model)
        formatIfAsked(for: model)
        guard let folder = UserDefaults.standard.string(forKey: "PointSnapshots") else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let steps: [(String, () -> Void)] = [
            ("1-note-with-tabs", {
                for note in model.notes.sorted(by: .modified).prefix(3) { model.newTab(noteID: note.id) }
                model.closeOtherTabs(model.panes[0].tabs.count - 1, inPane: 0)
                for note in model.notes.sorted(by: .modified).prefix(2) { model.newTab(noteID: note.id) }
            }),
            ("0-shortcuts", { model.isShowingShortcuts = true }),
            ("0b-shortcuts-closed", { model.isShowingShortcuts = false }),
            ("0c-settings", {
                // Settings, drawn offscreen (an app in the background can't open its window).
                let host = NSHostingView(rootView: SettingsView().environmentObject(model.store))
                host.frame = NSRect(x: 0, y: 0, width: 760, height: 540)
                let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false // Closed by hand below, and kept by this code.
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("0c-settings-window.png"))
                    window.close()
                }
            }),
            ("2-start-page", { model.newTab() }),
            ("3-start-page-browse", { model.togglePalette(.browse) }),
            ("3b-start-page-search-again", { model.togglePalette(.search) }),
            ("4-new-note", { model.createNote() }),
            ("5-palette-browse", {
                model.closeTab() // The new, empty note goes, as an untouched new note does.
                model.togglePalette(.browse)
            }),
            ("5b-palette-search", { model.togglePalette(.search) }),
            ("6-one-tab", {
                model.isPaletteShown = false
                model.closeOtherTabs(0, inPane: 0)
            }),
            ("8-split", { model.toggleSplit() }),
            ("9-no-list", { model.showsNoteList = false }),
            ("9b-tag-in-palette", {
                // A tag clicked with the sidebar hidden: its notes, browsed in the palette.
                if case .tag(let tag)? = model.tagNodes.first?.place { model.search(tag: tag) }
            }),
            ("7-note-in-folder", {
                // The deepest note, to show its path in the top bar.
                if let note = model.notes.max(by: { $0.id.filter { $0 == "/" }.count < $1.id.filter { $0 == "/" }.count }) {
                    model.selection = note.id
                }
            }),
        ]
        for (index, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(index) * 2) {
                step.1()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    save(model.window, to: directory.appendingPathComponent(step.0 + ".png"))
                }
            }
        }
    }

    /// `-PointScrollNote <note ID>`: opens that note and scrolls it partway down (by
    /// `-PointScrollBy`, 120 points unless given), to see what's under the top bar. For a
    /// screen capture of the window: the bar's effects don't show in a snapshot.
    private static func scrollNoteIfAsked(for model: VaultModel) {
        guard let id = UserDefaults.standard.string(forKey: "PointScrollNote") else { return }
        let amount = UserDefaults.standard.object(forKey: "PointScrollBy") == nil ? 120 : UserDefaults.standard.double(forKey: "PointScrollBy")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            model.selection = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let content = model.window?.contentView else { return }
                for scrollView in scrollViews(in: content) where scrollView.documentView is NSTextView {
                    let clip = scrollView.contentView
                    clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y + amount))
                    scrollView.reflectScrolledClipView(clip)
                }
                Trace.mark("scrolled \(id) by \(amount)")
            }
        }
    }

    /// `-PointUnfoldListBlock <rows>`, with `-PointScrollNote`: shows that many rows of the
    /// note's first `list` block, as Show all and Show more do.
    private static func unfoldListBlockIfAsked(for model: VaultModel) {
        let rows = UserDefaults.standard.integer(forKey: "PointUnfoldListBlock")
        guard rows > 0, let id = UserDefaults.standard.string(forKey: "PointScrollNote") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            EditorSession.live.allObjects.first { $0.note.id == id }?.showRows(rows, ofListBlock: 0)
            Trace.mark("unfolded the first list block of \(id) to \(rows) rows")
        }
    }

    /// `-PointEditListBlock edit|undo|insert|table`, with `-PointScrollNote`: after 3 seconds,
    /// in that note, changes its first `list` block as its filters and headings would (takes
    /// away its first condition, sorts by title, swaps its first two columns); or does that and
    /// undoes it; or puts a new list in at the note's end, which opens its filters; or makes
    /// its first `list` block a table, as Convert to table does.
    private static func editListBlockIfAsked(for model: VaultModel) {
        guard let step = UserDefaults.standard.string(forKey: "PointEditListBlock"),
              let id = UserDefaults.standard.string(forKey: "PointScrollNote") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard let session = EditorSession.live.allObjects.first(where: { $0.note.id == id }) else { return }
            if step == "table", let textView = session.debugTextView, let body = textView.listBlockBody(at: 0),
               let list = ListDefinition(block: (textView.string as NSString).substring(with: body)) {
                Task { await ListBlockEmbed.convertToTable(list, at: 0, ids: model.store.noteIDs(matching: list.query), session: session, store: model.store) }
                return
            }
            session.debugEditListBlock(step)
            Trace.mark("list block \(step) in \(id)")
        }
    }

    /// `-PointTypeTest <note ID>`: opens that note, scrolls it by `-PointScrollBy` (300),
    /// puts the cursor on the line in the middle of the view, then types `-PointTypeText`
    /// ("abc" and Return unless given) a key at a time through the window, tracing where the
    /// note is scrolled to after each key. A note that jumps while typing shows as a change.
    private static func typeTestIfAsked(for model: VaultModel) {
        guard let id = UserDefaults.standard.string(forKey: "PointTypeTest") else { return }
        let amount = UserDefaults.standard.object(forKey: "PointScrollBy") == nil ? 300 : UserDefaults.standard.double(forKey: "PointScrollBy")
        let text = UserDefaults.standard.string(forKey: "PointTypeText") ?? "abc\rdef\r"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            model.selection = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                guard let window = model.window, let content = window.contentView,
                      let view = scrollViews(in: content).lazy.compactMap({ $0.documentView as? MarkdownTextView }).first,
                      let scrollView = view.enclosingScrollView, let layoutManager = view.layoutManager, let container = view.textContainer else {
                    Trace.mark("type test: no editor"); return
                }
                let clip = scrollView.contentView
                clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y + amount))
                scrollView.reflectScrolledClipView(clip)
                let fraction = UserDefaults.standard.object(forKey: "PointTypeAt") == nil ? 0.5 : UserDefaults.standard.double(forKey: "PointTypeAt")
                let visibleTop = clip.bounds.minY + scrollView.contentInsets.top
                let y = visibleTop + (clip.bounds.maxY - visibleTop) * fraction
                let middle = NSPoint(x: container.lineFragmentPadding + 2, y: y - view.textContainerOrigin.y)
                var index = layoutManager.characterIndexForGlyph(at: layoutManager.glyphIndex(for: middle, in: container))
                // `-PointTypeIn <text>`: in the first place after there that has it (a table's cell, say).
                if let marker = UserDefaults.standard.string(forKey: "PointTypeIn") {
                    let found = (view.string as NSString).range(of: marker, range: NSRange(location: index, length: (view.string as NSString).length - index))
                    if found.location != NSNotFound { index = NSMaxRange(found) }
                }
                window.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: index, length: 0))
                Trace.mark("type test: scrolled \(clip.bounds.minY) inset \(scrollView.contentInsets.top) header \(view.headerHeight) cursor \(index)")
                @MainActor func next(_ keys: [Character]) {
                    guard let first = keys.first else {
                        for t in 1...8 {
                            DispatchQueue.main.asyncAfter(deadline: .now() + Double(t)) { Trace.mark("type test: +\(t)s \(clip.bounds.minY) header \(view.headerHeight)") }
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                            Trace.mark("type test: settled \(clip.bounds.minY) header \(view.headerHeight)")
                            NSApp.terminate(nil)
                        }
                        return
                    }
                    let key = String(first)
                    let before = clip.bounds.minY
                    let window = view.window ?? window
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                                                        isARepeat: false, keyCode: key == "\r" ? 36 : 0) {
                            window.sendEvent(event)
                        }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        let after = clip.bounds.minY
                        Trace.mark("type test: \(key == "\r" ? "⏎" : key) \(before) → \(after)\(abs(after - before) > 0.5 ? " JUMP \(after - before)" : "") header \(view.headerHeight) insets \(scrollView.contentInsets.top)/\(scrollView.contentInsets.bottom) clip \(clip.bounds.height) caret \(view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil).minY) responder \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "-")")
                        next(Array(keys.dropFirst()))
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { next(Array(text)) }
            }
        }
    }

    /// `-PointScrollTest <note ID>`: opens that (long) note and traces, as PASS or FAIL:
    /// whether a scroll to the end just after the width changes reaches the last line (the
    /// note's height not a guess); whether the line at the top stays there as the window
    /// narrows and widens and the sidebar hides and shows; and whether going to another tab
    /// and back comes back to the same place.
    private static func scrollTestIfAsked(for model: VaultModel) {
        guard let id = UserDefaults.standard.string(forKey: "PointScrollTest") else { return }
        func textView() -> MarkdownTextView? {
            guard let content = model.window?.contentView else { return nil }
            return scrollViews(in: content).lazy.compactMap { $0.documentView as? MarkdownTextView }.first
        }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("scroll test: \(ok ? "PASS" : "FAIL") \(name) \(detail)")
        }
        /// The character at the top, below the bars.
        func top() -> Int {
            guard let view = textView(), let scrollView = view.enclosingScrollView, let layoutManager = view.layoutManager,
                  let container = view.textContainer else { return -1 }
            let y = scrollView.contentView.bounds.minY + scrollView.contentInsets.top - view.textContainerOrigin.y
            return layoutManager.characterIndexForGlyph(at: layoutManager.glyphIndex(for: NSPoint(x: 5, y: y), in: container))
        }
        func scroll(toFraction fraction: CGFloat) {
            guard let view = textView(), let scrollView = view.enclosingScrollView else { return }
            let clip = scrollView.contentView
            let y = fraction >= 1 ? view.frame.height - clip.bounds.height : view.frame.height * fraction
            clip.scroll(to: NSPoint(x: 0, y: max(-scrollView.contentInsets.top, y)))
            scrollView.reflectScrolledClipView(clip)
        }
        /// Whether the note's last character is in sight.
        func endInSight() -> Bool {
            guard let view = textView(), let layoutManager = view.layoutManager, let container = view.textContainer else { return false }
            let length = (view.string as NSString).length
            let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: max(0, length - 1), length: 1), actualCharacterRange: nil)
            var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
            rect.origin.y += view.textContainerOrigin.y
            return view.visibleRect.intersects(rect)
        }
        func resize(by amount: CGFloat) {
            guard let window = model.window else { return }
            var frame = window.frame
            frame.size.width += amount
            window.setFrame(frame, display: true)
        }
        var steps: [(Double, @MainActor () -> Void)] = []
        var before = -1
        steps.append((2.5, {
            model.window?.setFrame(NSRect(x: 100, y: 100, width: 1100, height: 800), display: true)
            model.selection = id
        }))
        // Scrolling to the end soon after the width changes.
        for (index, amount) in [-180.0, 180, -260, 260].enumerated() {
            steps.append((1.5, {
                // From the top, so nothing else lays out the whole note.
                scroll(toFraction: 0)
                resize(by: amount)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    // The height a fast scroll would stop at, then the real one, all laid out.
                    guard let view = textView(), let layoutManager = view.layoutManager else { return }
                    let shown = view.frame.height
                    layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: (view.string as NSString).length))
                    view.sizeToFit()
                    scroll(toFraction: 1)
                    check("height real soon after resize \(index + 1)", abs(view.frame.height - shown) < 2 && endInSight(),
                          "height was \(Int(shown)), really \(Int(view.frame.height))")
                }
            }))
        }
        // The line at the top, through resizes and the sidebar.
        steps.append((1.2, { scroll(toFraction: 0.45) }))
        steps.append((0.5, { before = top() }))
        let changes: [(String, @MainActor () -> Void)] = [("narrower", { resize(by: -240) }), ("wider", { resize(by: 240) }),
                                                          ("sidebar toggled", { model.showsNoteList.toggle() }), ("sidebar toggled back", { model.showsNoteList.toggle() })]
        for (name, change) in changes {
            steps.append((0.1, change))
            steps.append((1.0, {
                let now = top()
                check("top line kept, \(name)", abs(now - before) < 80, "was \(before), now \(now)")
            }))
        }
        // Another tab and back.
        var selection = NSRange()
        steps.append((0.5, {
            textView()?.setSelectedRange(NSRange(location: max(0, before + 5), length: 0))
            selection = textView()?.selectedRange() ?? NSRange()
            before = top()
            let other = model.notes.first { $0.id != id }?.id
            model.newTab(noteID: other)
        }))
        steps.append((1.5, { model.selection = id }))
        steps.append((1.5, {
            let now = top()
            check("place kept across tabs", abs(now - before) < 80, "was \(before), now \(now)")
            check("cursor kept across tabs", textView()?.selectedRange() == selection, "was \(selection), now \(textView()?.selectedRange() ?? NSRange())")
            Trace.mark("scroll test: done")
            NSApp.terminate(nil)
        }))
        var delay = 0.0
        for (wait, step) in steps {
            delay += wait
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: step)
        }
    }

    /// `-PointMarkerClickTest <note ID>`: opens that note and ⌘-clicks across the start of
    /// each of its list items (where the bullet or checkbox is), tracing which ones open the
    /// highlight colours (closing the menu again), then plainly clicks the same places, tracing
    /// whether the text changed (a checkbox ticked).
    private static func markerClickTestIfAsked(for model: VaultModel) {
        guard let id = UserDefaults.standard.string(forKey: "PointMarkerClickTest") else { return }
        nonisolated(unsafe) var opened: [String] = []
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            // On the main thread, as menus are.
            guard let object = note.object as? NSMenu else { return }
            nonisolated(unsafe) let menu = object
            opened.append(menu.items.map(\.title).joined(separator: "/"))
            RunLoop.main.perform(inModes: [.eventTracking, .default, .modalPanel]) { menu.cancelTrackingWithoutAnimation() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            model.window?.setFrame(NSRect(x: 100, y: 100, width: 1100, height: 800), display: true)
            model.selection = id
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            guard let content = model.window?.contentView,
                  let view = scrollViews(in: content).lazy.compactMap({ $0.documentView as? MarkdownTextView }).first,
                  let layoutManager = view.layoutManager, let window = view.window else { return }
            @MainActor func click(_ point: NSPoint, command: Bool) {
                let location = view.convert(point, to: nil)
                if let event = NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: command ? .command : [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
                   let up = NSEvent.mouseEvent(with: .leftMouseUp, location: location, modifierFlags: command ? .command : [],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.postEvent(up, atStart: false) // For the text view's own tracking of the click.
                    view.mouseDown(with: event)
                }
            }
            let text = view.string as NSString
            var start = 0
            while start < text.length {
                let line = text.lineRange(for: NSRange(location: start, length: 0))
                let content = text.substring(with: line).trimmingCharacters(in: .newlines)
                start = NSMaxRange(line)
                guard content.hasPrefix("- ") || content.hasPrefix("1. ") else { continue }
                let rect = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: line.location), effectiveRange: nil)
                let y = rect.midY + view.textContainerOrigin.y
                opened = []
                var hits: [Int] = []
                for dx in stride(from: 0, through: 40, by: 2) {
                    let before = opened.count
                    click(NSPoint(x: view.textContainerOrigin.x + CGFloat(dx), y: y), command: true)
                    if opened.count > before { hits.append(dx) }
                }
                let menu = opened.first ?? "none"
                var ticked: [Int] = []
                for dx in stride(from: 0, through: 40, by: 2) {
                    let before = view.string
                    click(NSPoint(x: view.textContainerOrigin.x + CGFloat(dx), y: y), command: false)
                    if view.string != before {
                        ticked.append(dx)
                        view.undoManager?.undo()
                    }
                }
                Trace.mark("marker test: \(content) ⌘-click menu at \(hits.first ?? -1)…\(hits.last ?? -1): \(menu); plain click changed text at \(ticked.first ?? -1)…\(ticked.last ?? -1)")
            }
            NotificationCenter.default.removeObserver(observer)
            NSApp.terminate(nil)
        }
    }

    /// `-PointFocusField <n>`: four seconds in (after `-PointScrollNote` has opened a note),
    /// saves pictures of the window before the nth text field in it has the keyboard, with
    /// it, and after, to `-PointWindowSnapshot`'s path with -1, -2 and -3 added; then quits.
    /// `-PointFocusType <text>` types that into it first (`«` for `[`), and `-PointFocusTab YES`
    /// then presses Tab; the note's file is traced at the end.
    private static func focusFieldIfAsked(for model: VaultModel) {
        guard UserDefaults.standard.object(forKey: "PointFocusField") != nil,
              let path = UserDefaults.standard.string(forKey: "PointWindowSnapshot") else { return }
        let index = UserDefaults.standard.integer(forKey: "PointFocusField")
        func shot(_ n: Int) { save(model.window, to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-\(n).png"))) }
        // Longer for a big vault (`-PointFocusDelay`), which takes a while to open.
        let delay = UserDefaults.standard.object(forKey: "PointFocusDelay") != nil ? UserDefaults.standard.double(forKey: "PointFocusDelay") : 4
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = model.window else { return }
            // Top to bottom: they're found in no fixed order.
            let fields = views(of: NSTextField.self, in: window.contentView).filter { $0.isEditable }
                .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
            Trace.mark("focus test: fields \(fields.map { "\($0.placeholderString ?? "") \($0.convert($0.bounds, to: nil))" })")
            guard fields.indices.contains(index) else { return }
            shot(1)
            // A click on the field, through the window, as a person's would go.
            @MainActor func click(at point: NSPoint) {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        if type == .leftMouseUp { NSApp.postEvent(event, atStart: false) } else { window.sendEvent(event) }
                    }
                }
            }
            let frame = fields[index].convert(fields[index].bounds, to: nil)
            click(at: NSPoint(x: frame.minX + 20, y: frame.midY))
            // `-PointFocusTypeSlow "text"`: typed a character at a time, tracing how long each
            // one keeps the app busy (until the next turn of the run loop after it's drawn).
            if let typed = UserDefaults.standard.string(forKey: "PointFocusTypeSlow")?.replacingOccurrences(of: "«", with: "[") {
                // `-PointFocusTypeGap`: seconds between characters (0.15 if not given).
                let gap = UserDefaults.standard.object(forKey: "PointFocusTypeGap") != nil ? UserDefaults.standard.double(forKey: "PointFocusTypeGap") : 0.15
                @MainActor func type(_ characters: ArraySlice<Character>) {
                    guard let first = characters.first, let editor = window.firstResponder as? NSTextView else { return }
                    let character = String(first)
                    let start = CACurrentMediaTime()
                    // As key presses through the window, as a person's come ("⌫" deletes back;
                    // "↓", "↑", "←", "⇥", "⏎" and "⎋" are those keys).
                    _ = editor
                    let special: [String: (String, UInt16)] = ["⌫": ("\u{7F}", 51), "↓": ("\u{F701}", 125), "↑": ("\u{F700}", 126),
                                                               "←": ("\u{F702}", 123), "⇥": ("\t", 48), "⏎": ("\r", 36), "⎋": ("\u{1B}", 53)]
                    let (keys, keyCode) = special[character] ?? (character, 0)
                    let isArrow = [123, 125, 126].contains(keyCode)
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: isArrow ? [.numericPad, .function] : [],
                                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil,
                                                        characters: keys, charactersIgnoringModifiers: keys,
                                                        isARepeat: false, keyCode: keyCode) {
                            NSApp.sendEvent(event)
                        }
                    }
                    DispatchQueue.main.async {
                        window.displayIfNeeded()
                        CATransaction.flush()
                        DispatchQueue.main.async {
                            Trace.mark("slow type: \(character) took \(Int((CACurrentMediaTime() - start) * 1000)) ms")
                            DispatchQueue.main.asyncAfter(deadline: .now() + gap) { type(characters.dropFirst()) }
                        }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { type(Array(typed)[...]) }
            }
            if let typed = UserDefaults.standard.string(forKey: "PointFocusType")?.replacingOccurrences(of: "«", with: "[") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    (window.firstResponder as? NSTextView)?.insertText(typed, replacementRange: NSRange(location: NSNotFound, length: 0))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                Trace.mark("focus test: first responder \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
                shot(2)
                // `-PointFocusClick "left down"`: then a click that far left of the field's bottom
                // left corner and below it, such as on a suggestion, tracing the view it hits.
                if let text = UserDefaults.standard.string(forKey: "PointFocusClick") {
                    // ("up" before the second number goes above the field's bottom instead.)
                    let parts = text.replacingOccurrences(of: "up", with: "-").split(separator: " ").compactMap { Double($0) }
                    if parts.count == 2 {
                        let point = NSPoint(x: frame.minX - parts[0], y: frame.minY - parts[1])
                        let hit = window.contentView?.superview?.hitTest(point)
                        Trace.mark("focus test: click at \(point) hits \(hit.map { String(describing: type(of: $0)) } ?? "nil")")
                        // Both queued: sent at once, a button's mouse down tracks the mouse
                        // until a mouse up that, queued after it, never came. (SwiftUI's tap
                        // gestures don't take these clicks; buttons and fields do.)
                        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                                NSApp.postEvent(event, atStart: false)
                            }
                        }
                        Trace.mark("focus test: click queued")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            Trace.mark("focus test: after the click, \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil") holds \((window.firstResponder as? NSTextView)?.string ?? "-")")
                            shot(4)
                        }
                    }
                }
                if UserDefaults.standard.bool(forKey: "PointFocusTab"),
                   let tab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                                              isARepeat: false, keyCode: 48) {
                    window.sendEvent(tab)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        Trace.mark("focus test: after Tab, field holds \((window.firstResponder as? NSTextView)?.string ?? "-")")
                    }
                }
                // Away again, after Tab has had its effect (not while typing slowly).
                if UserDefaults.standard.string(forKey: "PointFocusTypeSlow") == nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { window.makeFirstResponder(nil) }
                }
                let slow = UserDefaults.standard.string(forKey: "PointFocusTypeSlow") != nil
                DispatchQueue.main.asyncAfter(deadline: .now() + (slow ? 12 : 3.5)) {
                    shot(3)
                    if let note = model.note(model.selection) {
                        Trace.mark("focus test: file now\n" + ((try? String(contentsOf: note.url, encoding: .utf8)) ?? "?"))
                    }
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// `-PointClickBack YES`: tries the back and forward arrows on the first side's bar
    /// with real mouse events sent through the window, as a person's clicks would go, and
    /// notes in the trace whether each step did what it should.
    /// `-PointSidebarCycle <n>`: hides and shows the sidebar n times (as ⌘S does), tracing the
    /// window's frame and the notes' width after each, to check the window ends where it began.
    /// `-PointWindowFrame "x y w h"` first places the window (to test the screen's edges);
    /// `-PointSidebarButton YES` toggles as the system's sidebar button does, instead of ⌘S.
    private static func cycleSidebarIfAsked(for model: VaultModel) {
        let count = UserDefaults.standard.integer(forKey: "PointSidebarCycle")
        // With a count of 0, only places the window (for screenshots).
        guard count > 0 || UserDefaults.standard.string(forKey: "PointWindowFrame") != nil else { return }
        func notesWidth() -> CGFloat {
            guard let window = model.window else { return 0 }
            return views(of: NSSplitView.self, in: window.contentView).first { ($0.delegate as? NSSplitViewController) != nil }
                .flatMap { $0.arrangedSubviews.last?.frame.width } ?? 0
        }
        func report(_ label: String) {
            guard let window = model.window else { return }
            Trace.mark("sidebar cycle \(label): sidebar \(model.showsNoteList ? "shown" : "hidden"), frame \(window.frame), notes \(notesWidth()), sidebar's view \(model.sidebarSplit.sidebarHost.view.frame), min \(window.minSize) content min \(window.contentMinSize)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if let text = UserDefaults.standard.string(forKey: "PointWindowFrame") {
                let parts = text.split(separator: " ").compactMap { Double($0) }
                if parts.count == 4 { model.window?.setFrame(NSRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3]), display: true) }
            }
            // Only to time an animation, which a window out of sight doesn't run: it comes over
            // whatever's being worked on, so ask first.
            if UserDefaults.standard.bool(forKey: "PointFrameLog") { model.window?.orderFrontRegardless() }
            if UserDefaults.standard.bool(forKey: "PointFrameLog") {
                FrameLog.shared.start(in: model.window)
                if UserDefaults.standard.bool(forKey: "PointFrameProbe") {
                    FrameLog.shared.probe = {
                        guard let window = model.window, let content = window.contentView else { return "" }
                        @MainActor func place(_ view: NSView?) -> String {
                            guard let view, view.window != nil else { return "-" }
                            let frame = view.convert(view.bounds, to: nil)
                            return "\(Int(frame.minX))+\(Int(frame.width))"
                        }
                        let tables = views(of: SidebarTableView.self, in: content)
                        let cells = tables.map { table in table.rows(in: table.visibleRect).length > 0 ? table.view(atColumn: 0, row: table.rows(in: table.visibleRect).location, makeIfNecessary: false) : nil }
                        let split = model.sidebarSplit.splitView
                        let button = views(of: NSHostingView<SidebarButton>.self, in: window.contentView?.superview).first
                        // Where the window server has the window, as against where AppKit has it.
                        let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window.windowNumber)) as? [[String: Any]])?.first
                        let bounds = (info?[kCGWindowBounds as String] as? [String: CGFloat]).map { "\(Int($0["X"] ?? 0))+\(Int($0["Width"] ?? 0))" } ?? "-"
                        return "server \(bounds) min \(Int(window.minSize.width))/\(Int(window.contentMinSize.width)) sliding \(model.isSidebarSliding) appkit \(Int(window.frame.minX))+\(Int(window.frame.width)) button \(place(button)) alpha \(button.map { $0.isHidden ? "hidden" : String(format: "%.2f", $0.alphaValue) } ?? "-") window \(Int(window.frame.width)) sidebar \(place(split.arrangedSubviews.first)) host \(place(split.arrangedSubviews.first?.subviews.first)) tables \(tables.map(place)) firstCells \(cells.map(place)) notes \(place(split.arrangedSubviews.last))"
                    }
                }
                // How many views each part of the window has: the window's layout visits them all.
                @MainActor func count(_ view: NSView) -> Int { 1 + view.subviews.reduce(0) { $0 + count($1) } }
                if let split = model.sidebarSplit.isViewLoaded ? model.sidebarSplit.splitView : nil {
                    Trace.mark("views: window \(model.window?.contentView?.superview.map(count) ?? 0), sidebar \(split.arrangedSubviews.first.map(count) ?? 0), notes \(split.arrangedSubviews.last.map(count) ?? 0), tree \(views(of: NSOutlineView.self, in: split).first.map(count) ?? 0)")
                }
            }
            report("start")
            // `-PointSidebarZoom YES`: the window fills the screen (zoomed) after the first hide,
            // so the sidebar shows again in place rather than widening the window.
            let zooms = UserDefaults.standard.bool(forKey: "PointSidebarZoom")
            for step in 0..<(count * 2) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(step) * (zooms ? 1.5 : 0.6)) {
                    if zooms, step == 1, let window = model.window, !window.isZoomed {
                        window.zoom(nil)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { report("zoomed") }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            model.showsNoteList.toggle()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { report("\(step + 1)") }
                        }
                        return
                    }
                    if UserDefaults.standard.bool(forKey: "PointSidebarButton") {
                        // As the system's sidebar button does.
                        let split = views(of: NSSplitView.self, in: model.window?.contentView).first { ($0.delegate as? NSSplitViewController) != nil }
                        (split?.delegate as? NSSplitViewController)?.toggleSidebar(nil)
                    } else {
                        model.showsNoteList.toggle()
                    }
                    FrameLog.shared.mark()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        report("\(step + 1)")
                        FrameLog.shared.report("\(step + 1) \(model.showsNoteList ? "show" : "hide")")
                    }
                }
            }
        }
    }

    /// `-PointCloseSplit <side>`: splits the window if it isn't (opening the first note on the
    /// new side), then closes that side (0 the left, 1 the right), to watch the other slide
    /// across.
    private static func closeSplitIfAsked(for model: VaultModel) {
        guard let text = UserDefaults.standard.string(forKey: "PointCloseSplit"), let side = Int(text) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if !model.isSplit {
                model.toggleSplit()
                if let other = model.notes.first(where: { $0.id != model.panes[0].tab.noteID }) { model.selection = other.id }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) {
            Trace.mark("closing split side \(side)")
            model.closePane(side)
        }
    }

    /// `-PointTabBar <tabs> [split] [markdown]`: opens that many notes in tabs (with `split`, the last on
    /// the other side) and scrolls them under the bars, for pictures of the tab row.
    private static func tabBarIfAsked(for model: VaultModel) {
        guard let spec = UserDefaults.standard.string(forKey: "PointTabBar") else { return }
        let words = spec.split(separator: " ")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            for note in model.notes.prefix(Int(words.first ?? "") ?? 3) { model.newTab(noteID: note.id) }
            model.closeTab(0, inPane: 0)
            if words.contains("split") { model.moveTabToOtherSide() }
            // With `markdown`: Markdown mode on the side being worked on only, as the View menu does.
            if words.contains("markdown") { model.showsMarkdown = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard UserDefaults.standard.object(forKey: "PointScrollBy") != nil, let content = model.window?.contentView else { return }
                for scrollView in scrollViews(in: content) where scrollView.documentView is NSTextView {
                    let clip = scrollView.contentView
                    clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y + UserDefaults.standard.double(forKey: "PointScrollBy")))
                    scrollView.reflectScrolledClipView(clip)
                }
            }
        }
    }

    /// `-PointOpenSplit empty|note`: unsplits the window if it's split, then opens a split,
    /// empty (⇧⌘S) or with another note on the new side (⌥⌘-click), to watch it slide in.
    private static func openSplitIfAsked(for model: VaultModel) {
        guard let kind = UserDefaults.standard.string(forKey: "PointOpenSplit") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if model.isSplit { model.mergeIntoTabs() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) {
            Trace.mark("opening split, \(kind)")
            if kind == "note", let other = model.notes.first(where: { !model.openNoteIDs.contains($0.id) }) {
                model.openToTheSide(other.id)
            } else {
                model.toggleSplit()
            }
        }
        // `-PointSplitLinks YES`: and the links panel opens on the left side only.
        if UserDefaults.standard.bool(forKey: "PointSplitLinks") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.4) {
                guard let first = model.panes.first else { return }
                model.toggleMargin(inPane: first.id)
            }
        }
    }

    /// `-PointCursorProbe YES`: traces the pointer's shape whenever it or the pointer's place
    /// changes, to check where the resize pointer shows.
    private static func probeCursorIfAsked(for model: VaultModel) {
        guard UserDefaults.standard.bool(forKey: "PointCursorProbe") else { return }
        var last = ""
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let window = model.window else { return }
                let cursor = NSCursor.current
                let name = cursor == .resizeLeftRight ? "resize" : cursor == .iBeam ? "ibeam" : cursor == .arrow ? "arrow" : "other"
                let point = window.mouseLocationOutsideOfEventStream
                let hit = window.contentView?.superview?.hitTest(point)
                var chain = "", view = hit
                for _ in 0..<12 { guard let v = view else { break }; chain += String(describing: type(of: v)).prefix(30) + "\(v.frame.integral) < "; view = v.superview }
                let grips = views(of: ResizeGrip.self, in: window.contentView?.superview).map { "\($0.convert($0.bounds, to: nil).integral) hidden \($0.isHiddenOrHasHiddenAncestor)" }
                let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
                let line = "x \(Int(point.x)) \(name) hit \(chain.prefix(40)) grips \(grips.count) responder \(responder)"
                if line != last { last = line; Trace.mark("cursor " + line + " key \(window.isKeyWindow)") }
            }
        }
    }

    private static func views<T: NSView>(of type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(of: type, in: $0) }
    }

    /// `-PointClickTree YES`: clicks a note in the list (a real mouse
    /// event), then picks a folder in the tree (by selecting its row, as AppKit does after a
    /// click: synthetic clicks don't reach SwiftUI's rows), tracing where the keyboard goes.
    /// Brings the app to the front.
    private static func clickTreeIfAsked(for model: VaultModel) {
        guard UserDefaults.standard.bool(forKey: "PointClickTree") else { return }
        func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
        }
        func describe(_ responder: NSResponder?) -> String {
            guard let responder else { return "nil" }
            return String(describing: type(of: responder))
        }
        func click(_ view: NSView, row: Int) {
            guard let window = model.window, let table = view as? NSTableView, row < table.numberOfRows else { return Trace.mark("tree test: no row \(row)") }
            let rect = table.convert(table.rect(ofRow: row), to: nil)
            let point = NSPoint(x: rect.midX, y: rect.midY)
            let hit = window.contentView?.superview?.hitTest(window.contentView!.superview!.convert(point, from: nil))
            Trace.mark("tree test: clicking \(type(of: table)) row \(row) at \(point), hits \(hit.map { String(describing: type(of: $0)) } ?? "nil")")
            func event(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            // The mouse-up waits in the queue, for whatever tracks the mouse after the down.
            if let up = event(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }
            if let down = event(.leftMouseDown) { window.sendEvent(down) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard let root = model.window?.contentView?.superview else { return }
            let lists = views(SidebarTableView.self, in: root)
            let trees = views(NSOutlineView.self, in: root) + views(NSTableView.self, in: root).filter { !($0 is SidebarTableView) && !($0 is NSOutlineView) }
            Trace.mark("tree test: lists \(lists.count) trees \(trees.map { String(describing: type(of: $0)) })")
            guard let list = lists.first, let tree = trees.first else { return }
            NSApp.activate(ignoringOtherApps: true)
            model.window?.makeKeyAndOrderFront(nil)
            click(list, row: 0)
            for delay in [0.2, 0.6] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { Trace.mark("tree test: after note click +\(delay): first responder \(describe(model.window?.firstResponder))") }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                // As AppKit does after a click on a row (synthetic clicks don't reach SwiftUI's rows).
                tree.selectRowIndexes([7], byExtendingSelection: false)
                for delay in [0.05, 0.3, 0.8, 1.5] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        Trace.mark("tree test: after tree click +\(delay): first responder \(describe(model.window?.firstResponder)) tree selected row \(tree.selectedRow) place \(model.place.key)")
                    }
                }
            }
        }
    }

    private static func clickBackIfAsked(for model: VaultModel) {
        guard UserDefaults.standard.bool(forKey: "PointClickBack") else { return }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("click test: \(ok ? "PASS" : "FAIL") \(name) \(detail)")
        }
        func click(back: Bool) {
            guard let window = model.window, let frame = window.contentView?.superview else { return }
            func clickViews(in view: NSView) -> [NSView] {
                (view is ClickArea.ClickView ? [view] : []) + view.subviews.flatMap(clickViews(in:))
            }
            let areas = clickViews(in: frame).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
            guard areas.count >= 2 else { return check("arrows found", false) }
            let rect = areas[back ? 0 : 1].convert(areas[back ? 0 : 1].bounds, to: nil)
            let point = NSPoint(x: rect.midX, y: rect.midY)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    window.sendEvent(event)
                }
            }
        }
        var steps: [@MainActor () -> Void] = []
        var a = "", b = ""
        steps.append {
            // Start from one side, with a fresh tab.
            if model.isSplit { model.mergeIntoTabs() }
            model.newTab()
            let open = Set(model.openNoteIDs)
            let picks = model.notes.filter { !open.contains($0.id) }.prefix(2).map(\.id)
            guard picks.count == 2 else { return check("enough notes", false) }
            (a, b) = (picks[0], picks[1])
            check("a new tab has Back off", !model.canTravel(back: true, inPane: 0))
            model.selection = a
            model.selection = b
            check("after A then B, Back is on", model.canTravel(back: true, inPane: 0))
        }
        steps.append { click(back: true) }
        steps.append {
            check("Back shows A", model.selection == a, "showing \(model.selection ?? "nil")")
            check("then Back is off, Forward on", !model.canTravel(back: true, inPane: 0) && model.canTravel(back: false, inPane: 0))
        }
        steps.append { click(back: false) }
        steps.append {
            check("Forward shows B", model.selection == b, "showing \(model.selection ?? "nil")")
            // A second tab has its own, empty, history; it opens A (not open anywhere now).
            model.newTab()
            check("another tab has its own history", !model.canTravel(back: true, inPane: 0))
            model.selection = a
            check("the other tab shows A", model.selection == a)
            // Back to the first tab, B, and back from there to A, which the other tab has.
            let first = model.panes[0].tabs.firstIndex { $0.noteID == b } ?? 0
            model.selectTab(first, inPane: 0)
        }
        steps.append { click(back: true) }
        steps.append {
            check("Back to a note open in another tab moves it here", model.selection == a, "showing \(model.selection ?? "nil")")
            check("that note is open once", model.openNoteIDs.filter { $0 == a }.count == 1)
            check("the other tab steps back (to a start page)", model.panes[0].tabs.contains { $0.noteID == nil })
        }
        for (index, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2 + Double(index) * 0.6, execute: step)
        }
    }

    /// `-PointTrashTest <note ID>`: deletes that note, checks it's listed in the trash, puts
    /// it back and checks it's back, noting each step in the trace.
    private static func trashIfAsked(for model: VaultModel) {
        guard let id = UserDefaults.standard.string(forKey: "PointTrashTest") else { return }
        func check(_ name: String, _ ok: Bool) { Trace.mark("trash test: \(ok ? "PASS" : "FAIL") \(name)") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard let note = model.note(id) else { return check("note found", false) }
            let imagesBefore = model.store.images.map(\.path).sorted()
            model.moveToTrash(note)
            check("gone from the notes", model.note(id) == nil)
            check("listed in the trash", model.trashedNotes.contains { $0.title == note.title })
            model.browse(.trash)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                // The images only it showed went with it.
                Trace.mark("trash test: images before \(imagesBefore), in the trash with it \(Set(imagesBefore).subtracting(model.store.images.map(\.path)).sorted())")
                guard let item = model.trashedNotes.first(where: { $0.title == note.title }) else { return check("still listed", false) }
                model.store.restore(item)
                check("gone from the trash", !model.trashedNotes.contains { $0.title == note.title })
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    check("back where it was", model.note(id) != nil)
                    Task {
                        await model.store.reload()
                        check("its images back", model.store.images.map(\.path).sorted() == imagesBefore)
                    }
                }
            }
        }
    }

    /// `-PointConflictTest "<note ID>|keep|theirs|leave|rename"`, with `-PointSaveDelay 60` so
    /// typing stays unsaved: opens the note, types a line, then changes the file as another app
    /// would, and checks the banner shows and nothing is overwritten. Then Keep Mine, Use
    /// Theirs, or leaving the note (a conflict copy). `rename` instead renames the note the
    /// open one links to first (`[[Conflict target]]`), and checks the typing and the new link
    /// both end up in the file. Each step is noted in the trace.
    private static func conflictIfAsked(for model: VaultModel) {
        guard let spec = UserDefaults.standard.string(forKey: "PointConflictTest"), let bar = spec.lastIndex(of: "|") else { return }
        let id = String(spec[..<bar]), mode = String(spec[spec.index(after: bar)...])
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("conflict test (\(mode)): \(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        func session() -> EditorSession? { EditorSession.live.allObjects.first { $0.note.id == id && $0.debugText != nil } }
        func start(tries: Int) {
            guard let note = model.note(id) else {
                if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { start(tries: tries - 1) } }
                else { check("note found", false, model.store.root?.path ?? "no vault") }
                return
            }
            run(note)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { start(tries: 20) }
        func run(_ note: Note) {
            model.selectFromList(id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let session = session(), let original = try? String(contentsOf: note.url, encoding: .utf8) else {
                    return check("note open", false)
                }
                NotificationCenter.default.post(name: .pointInsertText, object: model, userInfo: ["text": "Mine\n", "noteID": id])
                let mine = session.debugText ?? ""
                check("typing unsaved", mine.contains("Mine") && (try? String(contentsOf: note.url, encoding: .utf8)) == original)
                if mode == "rename" {
                    guard let target = model.note("Conflict target.md") else { return check("target found", false) }
                    model.store.rename(target, to: "Conflict target renamed")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        let file = (try? String(contentsOf: note.url, encoding: .utf8)) ?? ""
                        check("typing saved", file.contains("Mine"))
                        check("link updated in the file", file.contains("[[Conflict target renamed]]"), file)
                        check("editor shows both", (session.debugText ?? "").contains("Mine") && (session.debugText ?? "").contains("[[Conflict target renamed]]"))
                        check("no banner", session.conflict == nil)
                    }
                    return
                }
                // Another app adds a line, writing in place as Obsidian does.
                let theirs = original + "Theirs\n"
                try? Data(theirs.utf8).write(to: note.url)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    if case .changedElsewhere? = session.conflict { check("banner shows", true) } else { check("banner shows", false) }
                    NotificationCenter.default.post(name: .pointSaveNow, object: nil) // As switching apps does.
                    check("their text not overwritten", (try? String(contentsOf: note.url, encoding: .utf8)) == theirs)
                    check("my typing still showing", session.debugText == mine)
                    let folder = note.url.deletingLastPathComponent()
                    let copiesBefore = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0.contains("(conflict ") } ?? []
                    switch mode {
                    case "keep":
                        session.keepMine()
                        check("file has mine", (try? String(contentsOf: note.url, encoding: .utf8)) == mine)
                        check("banner gone", session.conflict == nil)
                    case "theirs":
                        session.useTheirs()
                        check("editor shows theirs", session.debugText == theirs)
                        check("file has theirs", (try? String(contentsOf: note.url, encoding: .utf8)) == theirs)
                        check("banner gone", session.conflict == nil)
                    default:
                        let other = model.notes.first { $0.id != id && !$0.id.hasPrefix("Conflict") }
                        if let other { model.selectFromList(other.id) }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            let copies = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0.contains("(conflict ") && !copiesBefore.contains($0) } ?? []
                            check("file still theirs", (try? String(contentsOf: note.url, encoding: .utf8)) == theirs)
                            let copy = copies.first.flatMap { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
                            check("conflict copy has mine", copy == mine, copies.joined(separator: ", "))
                        }
                    }
                }
            }
        }
    }

    /// `-PointReaderAddTest <words>`: in the note being read, selects the first `<words>`
    /// after the marker, chooses Add to Notes, then (with `-PointReaderHighlight <words>`)
    /// highlights those too; traces the text after each.
    private static func readerAddIfAsked() {
        guard let words = UserDefaults.standard.string(forKey: "PointReaderAddTest") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            @MainActor func find(_ view: NSView) -> MarkdownTextView? {
                if let text = view as? MarkdownTextView, text.isReading { return text }
                for sub in view.subviews { if let found = find(sub) { return found } }
                return nil
            }
            guard let view = NSApp.windows.compactMap({ $0.contentView.flatMap(find) }).first else {
                return Trace.mark("reader add test: no note being read")
            }
            let text = view.string as NSString
            let marker = text.range(of: "==---- Text ----==")
            let range = text.range(of: words, options: [], range: NSRange(location: NSMaxRange(marker), length: text.length - NSMaxRange(marker)))
            view.setSelectedRange(range)
            view.addSelectionToNotes(nil)
            Trace.mark("reader add test: after add\n\(view.string.prefix(700))")
            if let other = UserDefaults.standard.string(forKey: "PointReaderHighlight") {
                let now = view.string as NSString
                view.setSelectedRange(now.range(of: other, options: .backwards))
                view.toggleHighlight(nil)
                Trace.mark("reader add test: after highlight\n\(view.string.suffix(400))")
            }
        }
    }

    /// `-PointTrashOpenTest <before.png>|<after.png>`: opens three notes in tabs, pictures the
    /// window, moves the one showing to the trash, and pictures it again.
    private static func trashOpenIfAsked(for model: VaultModel) {
        guard let spec = UserDefaults.standard.string(forKey: "PointTrashOpenTest") else { return }
        let paths = spec.split(separator: "|").map(String.init)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            let notes = Array(model.store.notes.prefix(3))
            model.selection = notes[0].id
            model.newTab(noteID: notes[1].id)
            model.newTab(noteID: notes[2].id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                save(model.window, to: URL(fileURLWithPath: paths[0]))
                if let note = model.selectedNote { model.moveToTrash(note) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    Trace.mark("trash open test: tabs \(model.panes.map { $0.tabs.map { $0.noteID ?? "nil" } })")
                    save(model.window, to: URL(fileURLWithPath: paths[1]))
                    Trace.mark("trash open test: done")
                }
            }
        }
    }

    /// `-PointMoveManyTest <folder>`: opens a note, then moves it and the next four notes in
    /// the list into `<folder>` together (as dragging several onto a folder does), then opens
    /// other notes one by one, checking each shows its text.
    private static func moveManyIfAsked(for model: VaultModel) {
        guard let folder = UserDefaults.standard.string(forKey: "PointMoveManyTest") else { return }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("move many test: \(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        func describe(_ id: Note.ID?) -> String {
            guard let id else { return "no note" }
            let sessions = EditorSession.live.allObjects.filter { $0.note.id == id }
            return sessions.map { s in
                let tv = s.debugTextView
                return "loaded \(s.isLoaded) message \(s.message ?? "-") text \(s.debugText?.count ?? -1) alpha \(tv?.alphaValue ?? -1) window \(tv?.window != nil) frame \(tv.map { NSStringFromRect($0.frame) } ?? "-") scroll \(tv?.enclosingScrollView.map { NSStringFromRect($0.frame) } ?? "-") hidden \(tv?.enclosingScrollView?.isHiddenOrHasHiddenAncestor ?? true)"
            }.joined(separator: " | ")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            let notes = model.store.notes.filter { !$0.id.contains("/") }.prefix(8)
            guard notes.count >= 7, let root = model.store.root else { return check("enough notes", false) }
            try? FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
            Task {
                await model.reload()
                model.selection = notes[0].id
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    check("first shown", true, describe(model.selection))
                    model.listSelection = notes.prefix(5).map(\.id)
                    let dragged = Array(notes.prefix(5).map(\.id))
                    for item in dragged { model.drop(item, onFolder: folder) }
                    model.listSelection = []
                    Trace.mark("move many test: moved \(dragged.count); tab now \(model.selection ?? "nil")")
                    var steps: [Note.ID] = [notes[5].id, notes[6].id, model.selection ?? notes[5].id]
                    if notes.count > 7 { steps.append(notes[7].id) }
                    @MainActor func next(_ i: Int) {
                        guard i < steps.count else {
                            if let path = UserDefaults.standard.string(forKey: "PointMoveManySnapshot") { save(model.window, to: URL(fileURLWithPath: path)) }
                            Trace.mark("move many test: done")
                            return
                        }
                        model.selection = steps[i]
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated {
                            let shown = model.selection
                            let ok = EditorSession.live.allObjects.contains { $0.note.id == shown && $0.isLoaded && ($0.debugText?.isEmpty == false) && $0.debugTextView?.alphaValue == 1 && $0.debugTextView?.window != nil }
                            check("opened \(i) shows its text", ok, (shown ?? "nil") + ": " + describe(shown))
                            next(i + 1)
                        } }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { next(0) } }
                }
            }
        }
    }

    /// `-PointRenameOpenTest "<note ID>|<new title>"`: opens that note, types in it, puts the
    /// cursor and scroll somewhere, then renames it, and checks its editor stays as it was, on
    /// the renamed file: nothing loaded again, and typing before and after both saved there. With
    /// `-PointSheetSnapshot <file.png>`, a picture of the rename panel first. Then quits.
    private static func renameOpenIfAsked(for model: VaultModel) {
        guard let spec = UserDefaults.standard.string(forKey: "PointRenameOpenTest"), let bar = spec.lastIndex(of: "|") else { return }
        let id = String(spec[..<bar]), title = String(spec[spec.index(after: bar)...])
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("rename open test: \(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
        func after(_ seconds: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { step() }
        }
        after(4) {
            model.selectFromList(id)
            if let path = UserDefaults.standard.string(forKey: "PointSheetSnapshot") {
                after(1) { model.renaming = model.note(id) }
                after(2.5) {
                    Trace.mark("rename panel: \(model.window?.attachedSheet?.frame.size ?? .zero)")
                    save(model.window?.attachedSheet, to: URL(fileURLWithPath: path))
                    model.renaming = nil
                }
            }
        }
        after(8) {
            guard let note = model.note(id), let session = EditorSession.live.allObjects.first(where: { $0.note.id == id && $0.isShowing }),
                  let view = session.debugTextView else { check("note open", false); return NSApp.terminate(nil) }
            let middle = (view.string as NSString).range(of: "Line 40")
            view.setSelectedRange(NSRange(location: middle.location, length: 0))
            view.insertText("Before. ", replacementRange: view.selectedRange())
            view.scrollRangeToVisible(view.selectedRange())
            let scroll = view.enclosingScrollView?.contentView.bounds.minY ?? 0
            check("typing unsaved", read(note.url)?.contains("Before.") == false)
            model.rename(note, to: title)
            // Typed at once, before anything has been read again.
            view.insertText("Straight after. ", replacementRange: view.selectedRange())
            after(3) {
                guard let newID = model.panes[model.activePane].tab.noteID, let new = model.note(newID) else { check("tab follows", false); return NSApp.terminate(nil) }
                check("renamed", newID != id && new.title == title, "\(newID), \(new.title)")
                let now = EditorSession.live.allObjects.first { $0.note.id == newID && $0.isShowing }
                check("same editor", now === session && now?.debugTextView === view && view.window != nil)
                guard let now, let text = now.debugTextView else { check("an editor's open", false); return NSApp.terminate(nil) }
                check("its title is the new one", now.note.title == title, now.note.title)
                check("cursor kept", (text.string as NSString).substring(to: text.selectedRange().location).hasSuffix("Straight after. "))
                check("scroll kept", abs((text.enclosingScrollView?.contentView.bounds.minY ?? 0) - scroll) < 60)
                text.insertText("Later. ", replacementRange: text.selectedRange())
                now.save()
                let file = read(new.url) ?? ""
                check("file is what's shown", file == text.string)
                check("all the typing is in it", file.contains("Before. Straight after. Later. Line 40"))
                check("links to itself follow", !file.contains("[[" + note.name), file.components(separatedBy: "\n").first { $0.contains("[[") } ?? "")
                check("old file not made again", !FileManager.default.fileExists(atPath: note.url.path))
                check("no conflict or problem", now.conflict == nil && now.saveProblem == nil && now.message == nil)
                let files = (try? FileManager.default.contentsOfDirectory(atPath: new.url.deletingLastPathComponent().path)) ?? []
                check("no conflict copy", !files.contains { $0.contains("(conflict ") }, files.sorted().joined(separator: ", "))
                // Another note made with the old name is another note, in an editor of its own.
                let again = "Another note\n"
                try? Data(again.utf8).write(to: note.url)
                after(3) {
                    model.selectFromList(id)
                    after(2) {
                        let other = EditorSession.live.allObjects.first { $0.note.id == id && $0.isShowing }
                        check("a new note with the old name has its own editor", other != nil && other !== session && other?.debugText == again, other?.debugText ?? "none")
                        check("the renamed note is untouched", read(new.url) == file)
                        NSApp.terminate(nil)
                    }
                }
            }
        }
    }

    /// `-PointMovedElsewhereTest "<note ID>|rename|move|retitle|twostep|delete"`, with
    /// `-PointSaveDelay 60` and `-PointNoAlerts YES`: opens the note, types a line (unsaved), then
    /// changes its file outside Point, as the iPhone does through iCloud. `rename` renames it in
    /// its folder, `move` moves it to `Elsewhere/`, `retitle` renames it and changes its text,
    /// `twostep` takes it out of the vault for a scan before it comes back renamed, and `delete`
    /// deletes it. Checks the tab follows it and the typing is kept. Each step is in the trace.
    private static func movedElsewhereIfAsked(for model: VaultModel) {
        guard let spec = UserDefaults.standard.string(forKey: "PointMovedElsewhereTest"), let bar = spec.lastIndex(of: "|") else { return }
        let id = String(spec[..<bar]), mode = String(spec[spec.index(after: bar)...])
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("moved elsewhere test (\(mode)): \(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
        func start(tries: Int) {
            guard let note = model.note(id) else {
                if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { start(tries: tries - 1) } }
                else { check("note found", false, model.store.root?.path ?? "no vault") }
                return
            }
            run(note)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { start(tries: 20) }
        func run(_ note: Note) {
            model.selectFromList(id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let session = EditorSession.live.allObjects.first(where: { $0.note.id == id && $0.debugText != nil }),
                      let original = read(note.url), let root = model.store.root else { return check("note open", false) }
                NotificationCenter.default.post(name: .pointInsertText, object: model, userInfo: ["text": "Mine\n", "noteID": id])
                let mine = session.debugText ?? ""
                check("typing unsaved", mine.contains("Mine") && read(note.url) == original)
                let folder = note.url.deletingLastPathComponent()
                let fm = FileManager.default
                var newURL = folder.appendingPathComponent("Renamed elsewhere.md")
                switch mode {
                case "move":
                    let elsewhere = root.appendingPathComponent("Elsewhere", isDirectory: true)
                    try? fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
                    newURL = elsewhere.appendingPathComponent(note.url.lastPathComponent)
                    try? fm.moveItem(at: note.url, to: newURL)
                case "retitle":
                    try? fm.moveItem(at: note.url, to: newURL)
                    try? Data((original + "Theirs\n").utf8).write(to: newURL)
                case "twostep":
                    let outside = root.deletingLastPathComponent().appendingPathComponent("in-flight.md")
                    try? fm.removeItem(at: outside)
                    try? fm.moveItem(at: note.url, to: outside)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        check("still shown while it's away", model.note(id) != nil && model.store.notesByID[id] == nil)
                        try? fm.moveItem(at: outside, to: newURL)
                    }
                case "delete":
                    try? fm.removeItem(at: note.url)
                default:
                    try? fm.moveItem(at: note.url, to: newURL)
                }
                let newID = String(newURL.path.dropFirst(root.path.count + 1))
                DispatchQueue.main.asyncAfter(deadline: .now() + (mode == "delete" ? 6 : 3.5)) {
                    let shown = model.panes[model.activePane].tab.noteID
                    let copies = ((try? fm.contentsOfDirectory(atPath: newURL.deletingLastPathComponent().path)) ?? []).filter { $0.contains("(conflict ") }
                    switch mode {
                    case "delete":
                        check("note no longer shown", model.note(shown) == nil, shown ?? "nil")
                        check("typing kept as a draft", model.store.drafts?.draft(for: id)?.text == mine)
                    case "retitle":
                        check("tab follows", shown == newID, shown ?? "nil")
                        check("file has theirs", read(newURL) == original + "Theirs\n")
                        let copy = copies.first.flatMap { read(newURL.deletingLastPathComponent().appendingPathComponent($0)) }
                        check("conflict copy has mine", copy == mine, copies.joined(separator: ", "))
                    default:
                        check("tab follows", shown == newID, shown ?? "nil")
                        check("typing saved in the new file", read(newURL) == mine, read(newURL) ?? "missing")
                        check("old file not made again", !fm.fileExists(atPath: note.url.path))
                        check("no conflict copy", copies.isEmpty, copies.joined(separator: ", "))
                        let editor = EditorSession.live.allObjects.first { $0.note.id == newID && $0.debugText != nil }
                        check("editor shows the typing", editor?.debugText == mine)
                        check("no problem shown", editor?.saveProblem == nil && editor?.conflict == nil)
                    }
                }
            }
        }
    }

    /// `-PointLeftNoteTest <another note's ID>`: goes from the note open at launch to that one and
    /// back, as the first note's editor can be kept after it's left, then sends the note each
    /// command. Only the editor on screen may do them, and a note that's closed is changed in its
    /// file. The first editor is held on to, so there's always one left, unless
    /// `-PointLeftNoteFree YES`. Each step is noted in the trace.
    private static func leftNoteIfAsked(for model: VaultModel) {
        guard let other = UserDefaults.standard.string(forKey: "PointLeftNoteTest") else { return }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("left note test: \(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        func count(_ word: String, in text: String?) -> Int { (text ?? "").components(separatedBy: word).count - 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard let id = model.selection, id != other, let note = model.note(id), model.note(other) != nil else { return check("notes found", false) }
            @MainActor func editors(showing: Bool) -> [EditorSession] {
                EditorSession.live.allObjects.filter { $0.note.id == id && $0.debugTextView != nil && ($0.debugTextView?.window != nil) == showing }
            }
            func file() -> String { (try? String(contentsOf: note.url, encoding: .utf8)) ?? "<none>" }
            func post(_ name: Notification.Name, _ info: [String: Any]) {
                NotificationCenter.default.post(name: name, object: model, userInfo: info.merging(["noteID": id]) { $1 })
            }
            let template = FileManager.default.temporaryDirectory.appendingPathComponent("left-note-\(UUID().uuidString).md")
            @MainActor func apply(_ text: String) {
                try? Data(text.utf8).write(to: template)
                model.applyTemplate(at: template, to: id)
                try? FileManager.default.removeItem(at: template)
            }
            var held: [Any] = []
            if !UserDefaults.standard.bool(forKey: "PointLeftNoteFree") {
                for editor in editors(showing: true) { held += [editor, editor.debugTextView as Any] }
            }
            let steps: [@MainActor () -> Void] = [
                { model.selection = other },
                {
                    let all = EditorSession.live.allObjects.filter { $0.note.id == id }
                    Trace.mark("left note test: holding \(held.count / 2); in memory \(all.count), \(all.filter { $0.debugTextView != nil }.count) with their text")
                    check("note left", editors(showing: true).isEmpty)
                    check("a note that's left isn't taken as open", EditorSession.editing(id) == nil)
                    apply("Closedword\n")
                    check("template goes in the closed note's file", count("Closedword", in: file()) == 1)
                    EditorSession.reveal(NSRange(location: 0, length: 0), in: id)
                    check("a place to show waits for the note", EditorSession.hasPendingReveal(in: id))
                },
                { model.selection = id },
                {
                    let kept = editors(showing: false), before = kept.map(\.debugText)
                    Trace.mark("left note test: \(kept.count) kept, \(editors(showing: true).count) on screen")
                    guard let shown = editors(showing: true).first else { return check("note on screen", false) }
                    check("the place was shown", !EditorSession.hasPendingReveal(in: id))
                    check("commands go to the one on screen", EditorSession.editing(id) === shown)
                    apply("Templateword\n")
                    post(.pointInsertText, ["text": "Insertword\n"])
                    post(.pointSetProperty, ["key": "leftprop", "values": ["Propword"], "isList": false])
                    post(.pointAddTag, ["tag": "lefttag"])
                    for word in ["Templateword", "Insertword", "Propword", "lefttag"] { check("\(word) once on screen", count(word, in: shown.debugText) == 1) }
                    check("the ones kept are untouched", kept.map(\.debugText) == before)
                },
                {},
                {
                    let shown = editors(showing: true).first
                    for word in ["Closedword", "Templateword", "Insertword", "Propword", "lefttag"] { check("\(word) once in the file", count(word, in: file()) == 1, "\(count(word, in: file()))") }
                    check("file is as on screen", shown?.debugText == file())
                    check("no banner", shown?.conflict == nil && shown?.saveProblem == nil)
                    model.selection = other
                },
                {
                    let copies = ((try? FileManager.default.contentsOfDirectory(atPath: note.url.deletingLastPathComponent().path)) ?? []).filter { $0.contains("(conflict ") }
                    check("no conflict copy", copies.isEmpty, copies.joined(separator: ", "))
                    held = []
                    Trace.mark("left note test: done")
                },
            ]
            @MainActor func run(_ index: Int) {
                guard index < steps.count else { return }
                steps[index]()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { run(index + 1) }
            }
            run(0)
        }
    }

    /// `-PointSafetyTest YES`, with `-PointSaveDelay 60` and `-PointNoAlerts YES`, on a vault
    /// holding `Safe.md`, `Taken.md`, `Other.md` and `Gone.md`: the failures from the review of
    /// 27 October. A rename to a name that's taken, a save that fails (the file made read-only),
    /// a rename and a trash move while edits can't be saved, a trash move that fails, a kept
    /// draft offered when a note opens, a note deleted elsewhere, and an untitled note whose
    /// edits can't be saved. Each step is noted in the trace.
    private static func safetyIfAsked(for model: VaultModel) {
        guard UserDefaults.standard.bool(forKey: "PointSafetyTest") else { return }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("safety test: \(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        func session(_ id: Note.ID) -> EditorSession? { EditorSession.live.allObjects.first { $0.note.id == id && $0.debugText != nil } }
        func type(_ text: String, in id: Note.ID) {
            NotificationCenter.default.post(name: .pointInsertText, object: model, userInfo: ["text": text, "noteID": id])
        }
        func file(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "<none>" }
        func setWritable(_ url: URL, _ writable: Bool) {
            try? FileManager.default.setAttributes([.posixPermissions: writable ? 0o644 : 0o444], ofItemAtPath: url.path)
        }
        func showing(_ id: Note.ID) -> Bool { model.panes.contains { $0.tab.noteID == id } }
        // Steps a second and a half apart, each after the last.
        var steps: [() -> Void] = []
        func run(_ index: Int = 0) {
            guard index < steps.count else { return Trace.mark("safety test: done") }
            steps[index]()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { run(index + 1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard let root = model.store.root, let note = model.note("Safe.md") else { return check("vault", false) }
            let url = note.url, taken = root.appendingPathComponent("Taken.md")
            let takenBefore = file(taken)
            steps = [
                { model.selectFromList("Safe.md") },
                {
                    // A rename to a name that's taken: numbered, nothing written over, and the
                    // note goes on saving once it's renamed back.
                    type("One\n", in: "Safe.md")
                    model.store.rename(note, to: "Taken")
                    let numbered = root.appendingPathComponent("Taken 2.md")
                    check("rename to a taken name numbered", file(numbered).contains("One") && file(numbered).contains("title: Taken") && file(taken) == takenBefore)
                    if let renamed = model.note("Taken 2.md") { model.store.rename(renamed, to: "Safe") }
                    type("Two\n", in: "Safe.md")
                    check("still saves after", session("Safe.md")?.save() == true && file(url).contains("Two"), file(url))
                },
                {
                    // A save that fails: said so, and the edits kept as a draft.
                    setWritable(url, false)
                    type("Three\n", in: "Safe.md")
                    let session = session("Safe.md")
                    check("failed save reported", session?.save() == false && session?.saveProblem != nil, session?.saveProblem ?? "")
                    check("edits kept as a draft", model.store.drafts?.draft(for: "Safe.md")?.text.contains("Three") == true)
                    // Nothing moved while its edits can't be saved.
                    model.store.rename(note, to: "Renamed")
                    check("not renamed while unsaved", FileManager.default.fileExists(atPath: url.path)
                          && !FileManager.default.fileExists(atPath: root.appendingPathComponent("Renamed.md").path))
                    model.moveToTrash(note)
                    check("not trashed while unsaved", FileManager.default.fileExists(atPath: url.path) && showing("Safe.md"))
                },
                {
                    setWritable(url, true)
                    let session = session("Safe.md")
                    session?.retrySave()
                    check("saved once it can be", file(url).contains("Three") && session?.saveProblem == nil, file(url))
                    check("draft gone once saved", model.store.drafts?.draft(for: "Safe.md") == nil)
                },
                {
                    // A trash move that fails (the trash is a file, not a folder): the note stays open.
                    let trash = root.appendingPathComponent(".trash")
                    try? FileManager.default.removeItem(at: trash)
                    try? Data().write(to: trash)
                    model.moveToTrash(note)
                    check("failed trash move leaves it open", FileManager.default.fileExists(atPath: url.path) && showing("Safe.md"))
                    try? FileManager.default.removeItem(at: trash)
                    type("Four\n", in: "Safe.md")
                    check("and still saving", session("Safe.md")?.save() == true && file(url).contains("Four"))
                },
                {
                    // A draft kept from before, offered as the note opens.
                    try? model.store.drafts?.keep("Recovered\n", for: "Other.md")
                    model.selectFromList("Other.md")
                },
                {
                    let session = session("Other.md")
                    check("draft offered", session?.recoveredDraft?.text == "Recovered\n")
                    session?.restoreDraft()
                    check("draft restored and saved", file(root.appendingPathComponent("Other.md")) == "Recovered\n")
                    check("draft gone", model.store.drafts?.draft(for: "Other.md") == nil)
                },
                { model.selectFromList("Gone.md") },
                {
                    // Deleted in another app with edits unsaved: not written again unasked.
                    guard let gone = model.note("Gone.md"), let session = session("Gone.md") else { return check("Gone.md open", false) }
                    type("Edit\n", in: "Gone.md")
                    try? FileManager.default.removeItem(at: gone.url)
                    check("deleted note not recreated", session.save() == false && session.fileIsMissing
                          && !FileManager.default.fileExists(atPath: gone.url.path))
                    check("its edits kept", model.store.drafts?.draft(for: "Gone.md")?.text.contains("Edit") == true)
                    session.recreateFile()
                    check("written again when asked", file(gone.url).contains("Edit") && session.saveProblem == nil)
                },
                { model.createNote() },
                {
                    // An untitled note whose edits can't be saved isn't treated as empty.
                    guard let id = model.selection, model.store.isUntitled(id), let untitled = model.note(id) else {
                        return check("untitled note", false)
                    }
                    type("Hello untitled", in: id)
                    setWritable(untitled.url, false)
                    model.store.finishUntitledNote(id)
                    check("unsaved untitled note kept", FileManager.default.fileExists(atPath: untitled.url.path) && model.store.isUntitled(id))
                    setWritable(untitled.url, true)
                    model.store.finishUntitledNote(id)
                    // Named as its first line.
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
                    check("named once saved", names.contains("Hello untitled.md")
                          && !FileManager.default.fileExists(atPath: untitled.url.path))
                },
                { model.createNote() },
                {
                    // A new note named by hand keeps its name: typing a first line and leaving
                    // it doesn't rename it after that line.
                    guard let id = model.selection, model.store.isUntitled(id), let untitled = model.note(id) else {
                        return check("second untitled note", false)
                    }
                    model.rename(untitled, to: "Named by hand")
                },
                {
                    guard let id = model.selection, model.note(id)?.title == "Named by hand" else {
                        return check("named by hand", false, model.selection ?? "nothing selected")
                    }
                    check("named by hand, no longer untitled", !model.store.isUntitled(id))
                    type("A different first line\n", in: id)
                    model.store.finishUntitledNote(id)
                    check("name kept after typing", model.note(id)?.title == "Named by hand", model.note(id)?.title ?? "gone")
                },
            ]
            run()
        }
    }

    /// `-PointScanTest <other vault>`: the overlapping scans from the review of 27 October. A
    /// burst of 20 reloads (as a burst of changes from iCloud starts) runs one scan and one
    /// more, not 20; a note added during a burst is shown; and opening the other vault while
    /// this one's being scanned shows only the other vault's notes.
    private static func scanIfAsked(for model: VaultModel) {
        guard let other = UserDefaults.standard.string(forKey: "PointScanTest") else { return }
        let store = model.store
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("scan test: \(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard let root = store.root else { return check("vault", false) }
            let before = store.debugScans.started
            let added = root.appendingPathComponent("Added during burst \(UUID().uuidString.prefix(4)).md")
            for index in 0..<20 {
                if index == 10 { try? Data("New".utf8).write(to: added) }
                Task { await store.reload() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                let scans = store.debugScans.started - before
                check("a burst of 20 reloads coalesced", scans <= 3, "\(scans) scans")
                check("a note added during the burst is shown", store.notes.contains { $0.url.lastPathComponent == added.lastPathComponent })
                try? FileManager.default.removeItem(at: added)
                // Another vault opened while this one's being scanned.
                Task { await store.reload() }
                let otherURL = URL(fileURLWithPath: other)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                    store.debugOpen(otherURL)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                        let expected = (try? VaultScanner.scan(otherURL).count) ?? -1
                        let strays = store.notes.filter { !$0.url.path.hasPrefix(otherURL.path) }
                        check("only the other vault's notes", strays.isEmpty && store.notes.count == expected,
                              "\(store.notes.count) notes, \(strays.count) from the first vault, expected \(expected)")
                        Trace.mark("scan test: done")
                    }
                }
            }
        }
    }

    /// `-PointTabTest YES`, on a vault of at least four notes: opens four tabs, then checks
    /// their numbers, ⌥⌘1 to ⌥⌘9, and ⌃Tab: a quick one, one held until the palette shows, and
    /// one pressed twice. (Letting go of ⌃ is called directly: it can't be pressed from here.)
    /// `-PointTabTiming "a.md,b.md,c.md,d.md"`: opens those notes in tabs, then goes from tab
    /// to tab, tracing how long each switch keeps the app busy and how long until the new
    /// note's text shows (its editor is hidden until its header is measured).
    private static func tabTimingIfAsked(for model: VaultModel) {
        guard let spec = UserDefaults.standard.string(forKey: "PointTabTiming") else { return }
        let ids = spec.split(separator: ",").map(String.init)
        // Not napping: in the background, macOS held back the app's timers for seconds.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Timing tab switches")
        _ = Unmanaged.passRetained(activity as AnyObject)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            guard let window = model.window else { return }
            while model.numberedTabs.count > 1 { model.closeTab() }
            model.selection = ids[0]
            ids.dropFirst().forEach { model.newTab(noteID: $0) }
            let order = [0, 1, 2, 3, 0, 2, 1, 3, 0, 1, 2, 3, 2, 0, 3, 1]
            final class Times { var busy: Double? }
            @MainActor func step(_ n: Int) {
                guard n < order.count else { return NSApp.terminate(nil) }
                guard let note = model.note(ids[order[n]]), let contents = try? String(contentsOf: note.url, encoding: .utf8) else { return }
                let marker = String(contents.prefix(120))
                let start = CACurrentMediaTime()
                let times = Times()
                model.selectTab(order[n], inPane: 0)
                Trace.mark("tab timing: selectTab returned after \(Int((CACurrentMediaTime() - start) * 1000)) ms; window \(window.title) visible \(window.isVisible)")
                DispatchQueue.main.async {
                    Trace.mark("tab timing: first turn")
                    window.displayIfNeeded()
                    DispatchQueue.main.async { times.busy = CACurrentMediaTime() - start }
                }
                // Until a text view showing the note shows, checked each millisecond.
                @MainActor func poll() {
                    let shown = views(of: MarkdownTextView.self, in: window.contentView).filter {
                        $0.alphaValue > 0 && !$0.isHiddenOrHasHiddenAncestor && $0.window != nil && $0.string.hasPrefix(marker)
                    }
                    let elapsed = CACurrentMediaTime() - start
                    if elapsed > 1.9 {
                        Trace.mark("tab timing: views \(views(of: MarkdownTextView.self, in: window.contentView).map { "\($0.alphaValue) \($0.isHiddenOrHasHiddenAncestor) \($0.string.prefix(40).debugDescription)" }) want \(marker.prefix(40).debugDescription) selection \(model.selection ?? "-")")
                    }
                    if !shown.isEmpty || elapsed > 2 {
                        Trace.mark("tab timing: to tab \(order[n]) busy \(times.busy.map { Int($0 * 1000) } ?? -1) ms, shown \(shown.isEmpty ? "never" : "\(Int(elapsed * 1000)) ms")")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { step(n + 1) }
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { poll() }
                    }
                }
                poll()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { step(0) }
        }
    }

    private static func tabTestIfAsked(for model: VaultModel) {
        guard UserDefaults.standard.bool(forKey: "PointTabTest") else { return }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("tab test: \(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            let ids = Array(model.notes.prefix(4).map(\.id))
            guard ids.count == 4 else { return check("four notes", false) }
            // From one tab, whatever the last run left open.
            while model.numberedTabs.count > 1 { model.closeTab() }
            model.selection = ids[0]
            ids.dropFirst().forEach { model.newTab(noteID: $0) }
            @MainActor func at() -> Int { model.selection.flatMap(model.tabNumber(of:)) ?? 0 }
            func go(_ number: Int?) -> @MainActor () -> Void { { model.goToTab(number: number) } }
            let steps: [(Double, @MainActor () -> Void)] = [
                (0.2, { check("numbers follow tab order", ids.map(model.tabNumber(of:)) == [1, 2, 3, 4]) }),
                (0.2, {
                    let menu = NSApp.mainMenu?.items.first { $0.title == "View" }?.submenu?.items.first { $0.title == "Go to Tab" }?.submenu
                    let keys = (menu?.items ?? []).map { "\($0.title) \($0.keyEquivalent) \($0.keyEquivalentModifierMask == [.command, .option])" }
                    check("the menu has ⌥⌘1 to ⌥⌘9", keys.count == 9 && keys[2] == "Tab 3 3 true" && keys[8] == "Last Tab 9 true", "\(keys)")
                }),
                (0.2, go(2)), (0.2, { check("⌥⌘2 goes to tab 2", at() == 2, "\(at())") }),
                (0.2, go(nil)), (0.2, { check("⌥⌘9 goes to the last", at() == 4, "\(at())") }),
                (0.2, go(9)), (0.2, { check("past the end stays put", at() == 4, "\(at())") }),
                // Tab 2, then 4: a quick ⌃Tab goes back to 2, with no palette.
                (0.2, { model.beginTabSwitch(holding: .control); model.tabSwitchKeysChanged([]) }),
                (0.3, { check("quick ⌃Tab flips", at() == 2 && !model.isPaletteShown, "tab \(at()), palette \(model.isPaletteShown)") }),
                // Held until the palette shows: letting go goes to the tab before, 4.
                (0.2, { model.beginTabSwitch(holding: .control) }),
                (0.6, { check("held ⌃Tab shows the palette", model.isPaletteShown && model.paletteMode == .tabs) }),
                (0.2, { model.tabSwitchKeysChanged([.control, .shift]) }),
                (0.2, { check("another key held keeps it open", model.isPaletteShown) }),
                (0.2, { model.tabSwitchKeysChanged([]) }),
                (0.4, { check("letting go goes to the tab before", at() == 4 && !model.isPaletteShown, "tab \(at())") }),
                // Twice before it shows: one down from the tab before (2), which is 3.
                (0.2, { model.beginTabSwitch(holding: .control); model.togglePalette(.tabs) }),
                (0.6, { model.tabSwitchKeysChanged([]) }),
                (0.4, { check("⌃Tab twice moves down", at() == 3 && !model.isPaletteShown, "tab \(at())") }),
                (0.2, go(1)),
                (0.2, { model.moveTabToOtherSide() }),
                (0.4, { check("the left side's come first", model.tabNumber(of: ids[1]) == 1 && model.tabNumber(of: ids[0]) == 4,
                              "\(ids.map(model.tabNumber(of:)))") }),
                (0.2, { Trace.mark("tab test: done"); NSApp.terminate(nil) }),
            ]
            var delay = 0.5
            for (wait, step) in steps {
                delay += wait
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { step() } }
            }
        }
    }

    /// `-PointShortcutTest <note ID>`, on a note whose first line is a list item: presses ⇧⌘1 and
    /// ⇧⌘2 through the menus (orange and red highlights), gives orange ⌃⌘J and presses that, then
    /// ⌘F and ⌘E (Find in Note and Search Vault). Puts the shortcuts back as they were after.
    private static func shortcutTestIfAsked(for model: VaultModel) {
        guard let id = UserDefaults.standard.string(forKey: "PointShortcutTest") else { return }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            Trace.mark("shortcut test: \(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }
        @MainActor func press(_ characters: String, keyCode: UInt16, _ flags: NSEvent.ModifierFlags, unmodified: String) -> Bool {
            guard let window = model.window,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: unmodified, isARepeat: false, keyCode: keyCode) else { return false }
            return NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
        }
        @MainActor func session() -> EditorSession? { EditorSession.live.allObjects.first { $0.note.id == id && $0.debugText != nil } }
        let store = ShortcutStore.shared
        let saved = UserDefaults.standard.dictionary(forKey: "shortcuts")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            model.selectFromList(id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let text = session()?.debugText else { return check("note open", false) }
                // In front, as when the keys are pressed for real: menu commands go to the key
                // window, and the menus update for an app that's active.
                NSApp.activate(ignoringOtherApps: true)
                model.window?.makeKeyAndOrderFront(nil)
                model.window?.makeFirstResponder(nil)
                // The test note's own editor: in a split, the first in the window can be the other side's.
                if let editor = session()?.debugTextView ?? Self.views(of: MarkdownTextView.self, in: model.window?.contentView).first {
                    model.window?.makeFirstResponder(editor)
                    editor.setSelectedRange(NSRange(location: 3, length: 0))
                }
                @MainActor func menuKey(_ title: String) -> String {
                    func find(_ menu: NSMenu?) -> NSMenuItem? {
                        for item in menu?.items ?? [] {
                            if item.title == title { return item }
                            if let found = find(item.submenu) { return found }
                        }
                        return nil
                    }
                    guard let item = find(NSApp.mainMenu?.items.first { $0.title == "Format" }?.submenu) else { return "none" }
                    return "\(item.keyEquivalent) \(item.keyEquivalentModifierMask.rawValue)"
                }
                @MainActor func line() -> String { String((session()?.debugText ?? "").prefix(12)) }
                // Steps a little apart: a menu command's action runs just after its key is matched.
                @MainActor func menuItem(_ path: [String]) -> (NSMenu, Int)? {
                    var menu = NSApp.mainMenu
                    for title in path.dropLast() { menu = menu?.items.first { $0.title == title }?.submenu }
                    guard let menu, let index = menu.items.firstIndex(where: { $0.title == path.last }) else { return nil }
                    return (menu, index)
                }
                let editor = session()?.debugTextView ?? Self.views(of: MarkdownTextView.self, in: model.window?.contentView).first
                // An app in the background has no key window, so a menu command that goes to the
                // first responder finds no editor: the editor's command is sent to it directly, and
                // the menus are checked for their keys (their actions, which need the window in
                // front, can't be run here).
                let steps: [@MainActor () -> Void] = [
                    { check("editor takes the command", NSApp.sendAction(#selector(MarkdownTextView.highlightListItems(_:)), to: editor, from: MarkdownTextView.ListHighlightRequest(colour: "Orange"))) },
                    { check("it highlights orange", line().hasPrefix("- ? "), line())
                      NSApp.sendAction(#selector(MarkdownTextView.highlightListItems(_:)), to: editor, from: MarkdownTextView.ListHighlightRequest(colour: "Red")) },
                    { check("then red", line().hasPrefix("- ! "), line())
                      NSApp.sendAction(#selector(MarkdownTextView.highlightListItems(_:)), to: editor, from: MarkdownTextView.ListHighlightRequest(colour: nil)) },
                    { check("then none", line().hasPrefix("- ") && !line().hasPrefix("- ? ") && !line().hasPrefix("- ! "), line())
                      check("⇧⌘1 is a menu key", press("!", keyCode: 18, [.command, .shift], unmodified: "1"))
                      check("⇧⌘2 is a menu key", press("@", keyCode: 19, [.command, .shift], unmodified: "2"))
                      Trace.mark("shortcut test: Orange's key before \(menuKey("Orange"))")
                      store.set(Shortcut("j", control: true), for: .highlightOrange) },
                    { Trace.mark("shortcut test: Orange's key 0.6 s after \(menuKey("Orange"))") },
                    { Trace.mark("shortcut test: Orange's key 1.2 s after \(menuKey("Orange"))")
                      check("⌃⌘J is a menu key once set", press("\u{0A}", keyCode: 38, [.command, .control], unmodified: "j"))
                      check("palette label follows", store.label(for: .highlightOrange) == "⌃⌘J")
                      check("⌘E is a menu key", press("e", keyCode: 14, .command, unmodified: "e"))
                      check("⌘F is a menu key", press("f", keyCode: 3, .command, unmodified: "f"))
                      check("⌘E is Edit › Search Vault", menuItem(["Edit", "Search Vault"]).map { $0.0.items[$0.1].keyEquivalent } == "e")
                      check("⌘F is Edit › Find in Note", menuItem(["Edit", "Find in Note"]).map { $0.0.items[$0.1].keyEquivalent } == "f")
                      check("Browse Folders has no key", menuItem(["Edit", "Browse Folders"]).map { $0.0.items[$0.1].keyEquivalent } == "")
                      check("Run Command has no key", menuItem(["Edit", "Run Command…"]).map { $0.0.items[$0.1].keyEquivalent } == "") },
                ]
                for (index, step) in steps.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.6) { MainActor.assumeIsolated { step() } }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(steps.count) * 0.6) {
                    do {
                        // Back as they were, and the note too.
                        store.resetAll()
                        UserDefaults.standard.set(saved, forKey: "shortcuts")
                        if let editor = Self.views(of: MarkdownTextView.self, in: model.window?.contentView).first {
                            editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
                            editor.insertText(text, replacementRange: editor.selectedRange())
                        }
                        Trace.mark("shortcut test: done")
                    }
                }
            }
        }
    }

    /// `-PointFormatTest <note ID>`: opens the note, selects its first word, and runs the
    /// palette's own Bold, then Block Quote, commands, checking the note's text each time.
    private static func formatIfAsked(for model: VaultModel) {
        guard let id = UserDefaults.standard.string(forKey: "PointFormatTest") else { return }
        func check(_ name: String, _ ok: Bool, _ detail: String) { Trace.mark("format test: \(ok ? "PASS" : "FAIL") \(name) \(detail)") }
        func editor() -> NSTextView? {
            func find(_ view: NSView) -> NSTextView? {
                if let text = view as? NSTextView, text.isEditable, text.string.count > 3 { return text }
                return view.subviews.lazy.compactMap(find).first
            }
            return model.window?.contentView.flatMap(find)
        }
        func run(_ name: String) { PaletteCommand.all(for: model).first { $0.name == name }?.action() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            model.selection = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let text = editor() else { return check("editor found", false, "") }
                let start = (text.string as NSString).range(of: "Text").location
                guard start != NSNotFound else { return check("word found", false, text.string) }
                text.setSelectedRange(NSRange(location: start, length: 4))
                run("Bold")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    check("Bold", text.string.contains("**Text**"), text.string.replacingOccurrences(of: "\n", with: "⏎"))
                    run("Block Quote")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        check("Block Quote", text.string.contains("> **Text**"), text.string.replacingOccurrences(of: "\n", with: "⏎"))
                        text.undoManager?.undo()
                        text.undoManager?.undo()
                    }
                }
            }
        }
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews(in:))
    }

    static func save(_ window: NSWindow?, to url: URL) {
        guard let view = window?.contentView?.superview ?? window?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        Trace.mark("snapshot \(url.lastPathComponent)")
    }
}
/// `-PointFrameLog YES`, with `-PointSidebarCycle`: the time between the frames drawn while
/// the sidebar slides, from a display link, so a stutter shows as a long one.
@MainActor
final class FrameLog: NSObject {
    static let shared = FrameLog()
    private var link: AnyObject?
    private var times: [CFTimeInterval] = []
    private var since: CFTimeInterval = 0

    func start(in window: NSWindow?) {
        guard #available(macOS 14, *), let view = window?.contentView, link == nil else { return }
        // A watchdog: notes when the main thread doesn't answer for 100 ms.
        Thread.detachNewThread {
            while true {
                let asked = CACurrentMediaTime()
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + 0.1) == .timedOut {
                    answered.wait()
                    Trace.mark("main thread blocked \(Int((CACurrentMediaTime() - asked) * 1000)) ms")
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        let link = view.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @available(macOS 14, *)
    @objc private func tick(_ link: CADisplayLink) {
        times.append(link.timestamp)
        if let probe, CACurrentMediaTime() - since < 0.6 { Trace.mark("probe \(probe())") }
    }

    /// With `-PointFrameProbe YES`: where things are in the window, traced every frame of a slide.
    var probe: (() -> String)?

    func mark() { since = CACurrentMediaTime() }

    func report(_ label: String) {
        guard link != nil else { return }
        let frames = times.filter { $0 >= since }
        let gaps = zip(frames.dropFirst(), frames).map { ($0 - $1) * 1000 }
        let long = gaps.filter { $0 > 20 }
        Trace.mark("frames \(label): \(frames.count) frames, longest \(String(format: "%.0f", gaps.max() ?? 0)) ms, over 20 ms: \(long.map { String(format: "%.0f", $0) }), all: \(gaps.map { String(format: "%.0f", $0) }.joined(separator: " "))")
    }
}
#endif

#if DEBUG
/// One of `-PointPlaceSteps`'s steps on the open note: its chips, and typing in it.
@MainActor private func debugNoteStep(_ step: String, _ rest: String, model: VaultModel) {
    switch step {
    // The note's chips: open one's popover, keys sent to the window that has
    // the keyboard, text typed at the note's end or over a phrase, and the
    // start of the note as it is.
    case "open": model.selection = rest
    case "topic": model.openTag(rest)
    case "follow": model.open(.tag(rest), from: model.selection ?? "", inPane: model.panes[model.activePane].id) // As a tag clicked in the text.
    case "frompage": model.openFromPage(rest.hasPrefix("#") ? model.pageID(ofTag: String(rest.dropFirst())) : rest, inPane: model.panes[model.activePane].id)
    case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
    case "rows": // A picture of the note list's first rows: "dark <file>" or "<file>".
        func table(in view: NSView?) -> NSTableView? {
            if let table = view as? NSTableView, (table.delegate as? SidebarTable.Coordinator)?.parent.content == .notes { return table }
            return view?.subviews.lazy.compactMap { table(in: $0) }.first
        }
        let isDark = rest.hasPrefix("dark "), file = isDark ? String(rest.dropFirst(5)) : rest
        if let picture = (table(in: model.window?.contentView)?.delegate as? SidebarTable.Coordinator)?.rowsPicture(34, isDark: isDark),
           let data = picture.tiffRepresentation, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: file))
        }
    case "listscroll": // Scrolls the note list to this far down; "time" goes through it all, for how long a step takes.
        func table(in view: NSView?) -> NSTableView? {
            if let table = view as? NSTableView, (table.delegate as? SidebarTable.Coordinator)?.parent.content != .places, table.delegate is SidebarTable.Coordinator { return table }
            return view?.subviews.lazy.compactMap { table(in: $0) }.first
        }
        guard let table = table(in: model.window?.contentView), let list = table.enclosingScrollView else { break }
        func scroll(to y: CGFloat) { list.contentView.scroll(to: NSPoint(x: 0, y: y - list.contentInsets.top)); list.reflectScrolledClipView(list.contentView) }
        if rest == "time" {
            var held: [Double] = []
            for step in 0..<2000 {
                let began = CACurrentMediaTime()
                scroll(to: CGFloat(step) * 7)
                (table.delegate as? SidebarTable.Coordinator)?.holdHeading()
                held.append((CACurrentMediaTime() - began) * 1000)
            }
            held.sort()
            Trace.mark("listscroll: median \(held[1000]) ms, 99% \(held[1980]) ms, longest \(held[1999]) ms")
        } else if rest.hasPrefix("/") { // A picture of the list and the heading held over it, the blur left out.
            let size = list.bounds.size, held = list.subviews.first { $0 is HeldHeading && !$0.isHidden }
            func drawn(_ view: NSView?) -> NSImage? {
                guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
                view.cacheDisplay(in: view.bounds, to: rep)
                let image = NSImage(size: view.bounds.size)
                image.addRepresentation(rep)
                return image
            }
            Trace.mark("list: bar \(model.topBarHeight), inset \(list.contentInsets.top), first row \(table.rect(ofRow: 0)), at \(list.convert(list.bounds, to: nil)) in \(model.window?.contentView?.bounds.size ?? .zero)")
            let bar = list.contentInsets.top, covered = bar + ((list as? BarEdgeScrollView)?.heldHeight ?? 0)
            let image = NSImage(size: size)
            image.lockFocus()
            NSColor.white.setFill()
            NSRect(origin: .zero, size: size).fill()
            drawn(list.contentView)?.draw(in: NSRect(origin: .zero, size: list.contentView.bounds.size))
            NSColor.systemYellow.withAlphaComponent(0.25).setFill()
            NSRect(x: 0, y: size.height - covered, width: size.width, height: covered).fill(using: .sourceOver)
            if let held { drawn(held)?.draw(in: NSRect(x: 0, y: size.height - bar - held.bounds.height, width: held.bounds.width, height: held.bounds.height)) }
            image.unlockFocus()
            if let data = image.tiffRepresentation, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: rest)) }
        } else if rest == "meet" { // On to where the next heading is pushing the one held.
            var y = list.contentView.bounds.minY + list.contentInsets.top
            for _ in 0..<5000 {
                y += 3
                scroll(to: y)
                let height = (list as? BarEdgeScrollView)?.heldHeight ?? 0
                if height > 0, height < 20 { break }
            }
        } else if rest.hasPrefix("by ") { // On by this much.
            scroll(to: list.contentView.bounds.minY + list.contentInsets.top + (Double(rest.dropFirst(3)) ?? 0))
        } else {
            scroll(to: Double(rest) ?? 0)
        }
    case "sortpeople": if let sort = PeopleSort(rawValue: rest) { model.store.peopleSort = sort }
    case "letter": // As the letter down the side of People; and how long it took, with who's at the top.
        func table(in view: NSView?) -> NSTableView? {
            if let table = view as? NSTableView, (table.delegate as? SidebarTable.Coordinator)?.parent.content != .places, table.delegate is SidebarTable.Coordinator { return table }
            return view?.subviews.lazy.compactMap { table(in: $0) }.first
        }
        guard let table = table(in: model.window?.contentView), let list = table.enclosingScrollView else { break }
        let began = CACurrentMediaTime()
        (table.delegate as? SidebarTable.Coordinator)?.scroll(toLetter: rest)
        table.layoutSubtreeIfNeeded()
        let took = (CACurrentMediaTime() - began) * 1000
        let row = table.row(at: NSPoint(x: 20, y: list.contentView.bounds.minY + list.contentInsets.top + 4))
        Trace.mark("letter \(rest): row \(row) of \(table.numberOfRows) at the top, \(took) ms")
    case "scrub": // Presses on the letters beside People this far down them (0 to 1) and draws on to the second; "up" lets go.
        func table(in view: NSView?) -> NSTableView? {
            if let table = view as? NSTableView, (table.delegate as? SidebarTable.Coordinator)?.parent.content != .places, table.delegate is SidebarTable.Coordinator { return table }
            return view?.subviews.lazy.compactMap { table(in: $0) }.first
        }
        guard let window = model.window, let list = table(in: window.contentView)?.enclosingScrollView else { break }
        let frame = list.convert(list.bounds, to: nil), insets = list.contentInsets, height = frame.height - insets.top - insets.bottom - 12
        let letters = min(height, 26 * 20)
        func send(_ type: NSEvent.EventType, _ part: Double) {
            let y = frame.maxY - insets.top - 6 - (height - letters) / 2 - letters * part
            if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: frame.maxX - 8, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(event) }
        }
        let parts = rest.split(separator: " ").compactMap { Double($0) }
        let at = NSPoint(x: frame.maxX - 8, y: frame.midY)
        Trace.mark("scrub: list \(frame), pressing on \(window.contentView?.superview?.hitTest(at).map { "\(type(of: $0))" } ?? "nothing"), window key \(window.isKeyWindow)")
        if parts.count == 2 { send(.leftMouseDown, parts[0])
            send(.leftMouseDragged, parts[1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                let top = list.contentView.bounds.minY + list.contentInsets.top
                Trace.mark("scrubbed: list at \(top)")
            }
        } else { send(.leftMouseUp, 0.5) }
    case "listkeys": // The keyboard in the note list, then "up" or "down" so many times: where the row picked ends up.
        func table(in view: NSView?) -> NSTableView? {
            if let table = view as? NSTableView, (table.delegate as? SidebarTable.Coordinator)?.parent.content != .places, table.delegate is SidebarTable.Coordinator { return table }
            return view?.subviews.lazy.compactMap { table(in: $0) }.first
        }
        guard let window = model.window, let table = table(in: window.contentView), let list = table.enclosingScrollView else { break }
        window.makeFirstResponder(table)
        let parts = rest.split(separator: " "), isUp = parts.first == "up"
        for _ in 0..<(parts.last.flatMap { Int($0) } ?? 1) {
            let arrow = String(UnicodeScalar(isUp ? NSUpArrowFunctionKey : NSDownArrowFunctionKey)!)
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: isUp ? 126 : 125) { table.keyDown(with: event) }
        }
        let row = table.rect(ofRow: table.selectedRow)
        Trace.mark("listkeys: row \(table.selectedRow) is \(row.minY - list.contentView.bounds.minY - list.contentInsets.top) below the bar, \(row.height) high")
    case "bookmark": model.store.toggleBookmark(rest) // Bookmarks a note, or takes its bookmark off.
    case "sortday": model.sortByDay()
    case "dates": if let style = VaultModel.ListDateStyle(rawValue: rest) { model.listDateStyle = style }
    case "sort": if let sort = NoteSort(rawValue: rest) { model.sort = sort }
    case "person": model.selection = model.store.opened(Subject.person(rest).pageID)
    case "undotree": model.store.undoTopicChange()
    case "sortpage": // "title" or "type up", in the first table below a topic's text.
        let parts = rest.split(separator: " ").map(String.init)
        func tables(in view: NSView) -> [ListNSTableView] { ((view as? ListNSTableView).map { [$0] } ?? []) + view.subviews.flatMap(tables) }
        let table = model.window?.contentView.flatMap { tables(in: $0).first }
        table?.sortDescriptors = [NSSortDescriptor(key: parts[0], ascending: parts.count > 1)]
    case "insert": // Where the keyboard is in the window, whether or not it's in front.
        (model.window?.firstResponder as? NSTextView)?.insertText(rest, replacementRange: NSRange(location: NSNotFound, length: 0))
    case "leave": model.window?.makeFirstResponder(nil)
    case "pagescroll": // Scrolls the page made for a tag this far down; "time" goes through it all, for how long a step takes.
        func tables(in view: NSView) -> [ListNSTableView] { ((view as? ListNSTableView).map { [$0] } ?? []) + view.subviews.flatMap(tables) }
        let found = model.window?.contentView.map(tables) ?? []
        guard let first = found.first?.enclosingScrollView, let page = first.superview?.enclosingScrollView, let document = page.documentView else { Trace.mark("no tables on the page"); break }
        func scroll(to y: CGFloat) { page.contentView.scroll(to: NSPoint(x: 0, y: y - page.contentInsets.top)); page.reflectScrolledClipView(page.contentView) }
        if rest == "time" {
            var held: [Double] = []
            for step in 0..<400 {
                let y = CGFloat(step) * 12
                guard y < document.frame.height - page.frame.height else { break }
                let start = Date()
                scroll(to: y); page.window?.layoutIfNeeded(); page.window?.displayIfNeeded()
                held.append(Date().timeIntervalSince(start) * 1000)
            }
            held.sort()
            if !held.isEmpty { Trace.mark("page scroll: \(held.count) steps, median \(String(format: "%.1f", held[held.count / 2])) ms, 95th \(String(format: "%.1f", held[held.count * 95 / 100])) ms, worst \(String(format: "%.1f", held.last!)) ms") }
        } else {
            scroll(to: CGFloat(Double(rest) ?? 0))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                Trace.mark("page at \(rest) of \(document.frame.height): bounds \(page.contentView.bounds.minY), insets \(page.contentInsets.top), tables \(found.map { "\($0.numberOfRows) rows held \(($0.enclosingScrollView as? PassThroughScrollView)?.stickOffset ?? -1) widths \($0.tableColumns.map(\.width)) of \($0.enclosingScrollView?.frame.width ?? 0)" })")
            }
        }
    case "morerows": NotificationCenter.default.post(name: .init("PointDebugMoreRows"), object: nil)
    case "topicmenu": Trace.mark("menu: \(model.tagMenuItems(rest, isOpen: true).map(\.title))")
    case "describe": model.describing = model.shownNote(model.selection)?.id ?? model.selection
    case "notice": Trace.mark("notice: \(model.store.vaultChangeNotice?.text ?? "none")")
    case "renametopic": // "Forms>Form design", in every note that has it; "undotopic" undoes it.
        let parts = rest.split(separator: ">").map(String.init)
        model.store.rename(.tag(parts[0]), to: parts[1])
    case "undotopic": model.store.undoLastVaultChange()
    case "topiccount": Trace.mark("topic \(rest): \(model.store.topicCounts[rest.lowercased()] ?? 0) notes, in \(model.store.topicTree.path(to: rest)), in tree \(model.store.topicTree.contains(rest)), open \(model.selection ?? "-")")
    case "picker": NotificationCenter.default.post(name: .init("PointDebugPicker"), object: rest)
    case "unfold": // "Design" or "Design>Service design", in the topic tree.
        let path = rest.split(separator: ">").map(String.init), key = "expandedSidebarFolders"
        let open = Set((UserDefaults.standard.string(forKey: key) ?? "").split(separator: "\n").map(String.init)).union([VaultModel.expansionKey(topic: path.last!, above: path.dropLast())])
        UserDefaults.standard.set(open.sorted().joined(separator: "\n"), forKey: key)
    case "moving": model.editingTopics = .move(rest)
    case "perform": // "Forms>Design": Forms made part of Design.
        let parts = rest.split(separator: ">").map(String.init)
        model.perform(.move(parts[0]), with: parts.count > 1 ? parts[1] : nil)
        Trace.mark("now \(model.store.topicTree.path(to: parts[0]) + [parts[0]])")
    case "popover": // A picture of the popover open now, to the file named.
        DebugSnapshots.save(model.window?.childWindows?.first, to: URL(fileURLWithPath: rest))
    case "topics": // What the note being worked on has for topics, in its text.
        let text = model.selectedNote.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) } ?? ""
        Trace.mark("topics in the file: \(TopicSuggester.topics(in: Frontmatter.parse(text)).count), \(Frontmatter.parse(text)?.properties.map(\.key) ?? [])")
    case "chip": NotificationCenter.default.post(name: .init("PointDebugChip"), object: rest)
    case "adding": // The card's last row: "open", or what it understands itself.
        if rest == "open" { NotificationCenter.default.post(name: .pointAddProperty, object: model) }
        else { NotificationCenter.default.post(name: .init("PointDebugAdding"), object: rest) }
    case "rings": // Which views in the open popover would draw a focus ring, and which has the keyboard.
        if let popover = NSApp.windows.first(where: { String(describing: Swift.type(of: $0)).contains("Popover") && $0.isVisible }) {
            func pickers(in view: NSView) -> [NSView] { (view is NSDatePicker || view is NSTextField ? [view] : []) + view.subviews.flatMap(pickers) }
            Trace.mark("keyboard on \(popover.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "none"); rings \(popover.contentView.map(pickers)?.map { "\(Swift.type(of: $0)) \($0.focusRingType.rawValue)" } ?? [])")
        }
    case "properties": model.toggleProperties()
    case "sidebar": model.toggleNoteList()
    case "escape": // As typed, past whatever watches for it.
        if let window = model.window, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                  windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) { NSApp.postEvent(event, atStart: false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Trace.mark("margin over the note \(model.marginOverNote != nil)") }
    case "top": // How far each side's note is scrolled from its top.
        func scrolls(in view: NSView) -> [BarEdgeScrollView] { ((view as? BarEdgeScrollView).map { $0.documentView is MarkdownTextView ? [$0] : [] } ?? []) + view.subviews.flatMap(scrolls) }
        Trace.mark("from the top \(model.window?.contentView.map(scrolls)?.map { "\(Int($0.contentView.bounds.minY + $0.contentInsets.top)) under \(Int($0.contentInsets.top))" } ?? [])")
    case "activate": model.activate(pane: model.panes[min(Int(rest) ?? 0, model.panes.count - 1)].id)
    case "layout": // The sidebar, the widths, and which sides show the margin.
        Trace.mark("layout: sidebar \(model.showsNoteList) \(Int(model.sidebarWidth)), window \(Int(model.window?.frame.width ?? 0)), notes \(Int(model.sidebarSplit.notesWidth)), margins \(model.panes.map { model.showsMargin(inPane: $0.id) }) room \(model.panes.map { model.sidesWithMarginRoom.contains($0.id) })")
    case "togglemargin": model.toggleMargin()
    case "split": model.toggleSplit()
    case "picture": // A picture of the window as it is now, to the file named.
        DebugSnapshots.save(model.window, to: URL(fileURLWithPath: rest))
    case "width": // Resizes the window, as by dragging its edge.
        if let window = model.window, let width = Double(rest) { window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: width, height: window.frame.height)), display: true) }
    case "named": Trace.mark("open: \(model.panes.map { $0.tabs.map { $0.noteID ?? "-" } }), title \(model.selectedNote?.title ?? "-")")
    case "movetop": // "folder:Blog>everything": as dragged there; no ">", to the end.
        let keys = rest.split(separator: ">").map(String.init)
        let shown = model.sidebarRows(collapsed: [], content: .places).compactMap(model.topKey(of:))
        model.store.changeSidebar("Couldn’t move it") { $0.moveAtTop(keys[0], before: keys.count > 1 ? keys[1] : nil, shown: shown) }
        Trace.mark("top: \(model.sidebarRows(collapsed: [], content: .places).compactMap(model.topKey(of:)))")
    case "room": // How much the note's text leaves for the margin.
        func texts(in view: NSView) -> [MarkdownTextView] { (view as? MarkdownTextView).map { [$0] } ?? view.subviews.flatMap(texts) }
        Trace.mark("room \(model.window?.contentView.map(texts)?.map(\.trailingReserve) ?? [])")
    case "margin", "slide": // Shows or hides the margin, or opens a note, tracing where the text is as it slides.
        func text(in view: NSView) -> MarkdownTextView? { (view as? MarkdownTextView) ?? view.subviews.lazy.compactMap(text).first }
        if step == "margin" { model.store.showsMargin.toggle() } else { model.selection = rest }
        var last = CACurrentMediaTime(), longest = 0.0, places: [Int] = []
        let until = last + 0.7
        Task { @MainActor in
            while last < until {
                try? await Task.sleep(for: .milliseconds(10))
                let now = CACurrentMediaTime()
                longest = max(longest, now - last)
                last = now
                let layer = model.window?.contentView.flatMap(text)?.layer
                let x = Int(layer?.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat ?? 0)
                if places.last != x { places.append(x) }
            }
            Trace.mark("\(step) \(rest): text from its place \(places), longest wait \(Int(longest * 1000)) ms")
        }
    case "reader": model.toggleReaderMode()
    case "palette":
        let words = rest.split(separator: " ", maxSplits: 1).map(String.init)
        if words.count > 1 { model.paletteSeed = words[1] }
        model.togglePalette(words.first == "commands" ? .commands : words.first == "tabs" ? .tabs : words.first == "folders" ? .browse : .search)
    case "bindings":
        let unbound = PaletteCommand.all(for: model).filter { $0.binding == nil }
        Trace.mark("no keybinding, though it has keys: \(unbound.filter { $0.shortcut != nil }.map(\.name))")
        Trace.mark("no keybinding: \(unbound.map(\.name).filter { !$0.hasPrefix("Apply Template “") })")
    case "frames": Trace.mark("side \(String(describing: model.targetPaneFrame)) of \(model.paneFrames), window \(model.window?.frame.size ?? .zero)")
    case "values": NotificationCenter.default.post(name: .init("PointDebugValues"), object: rest) // Opens a filter chip's pop-out.
    case "scroll": // Scrolls the palette's list (or the pop-out's) down by some points.
        func scrollViews(in view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews) }
        for list in NSApp.windows.compactMap(\.contentView).flatMap(scrollViews) where !(list.documentView is NSTableView || list.documentView is NSTextView) && list.frame.width < 500 {
            list.contentView.scroll(to: NSPoint(x: 0, y: Double(rest) ?? 60)); list.reflectScrolledClipView(list.contentView)
        }
    case "submit": // ⌘↩, as the field gets it.
        if let window = model.window, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: rest == "command" ? .command : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                  windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) { NSApp.postEvent(event, atStart: false) }
    case "key":
        let characters = ["tab": "\t", "return": "\r", "escape": "\u{1b}", "x": "x"][rest] ?? ""
        let codes: [String: UInt16] = ["tab": 48, "left": 123, "right": 124, "return": 36, "escape": 53, "x": 7]
        let popover = NSApp.windows.first { String(describing: Swift.type(of: $0)).contains("Popover") && $0.isVisible }
        if let code = codes[rest], let window = popover ?? model.window?.attachedSheet ?? model.window,
           let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) { window.sendEvent(event) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Trace.mark("first responder \(model.window?.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "none")") }
    case "title":
        func fields(in view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        if let content = model.window?.contentView, let title = fields(in: content).first(where: { $0.placeholderString == "Title" }) { model.window?.makeFirstResponder(title) }
    case "write":
        if let id = model.shownNote(model.selection)?.id, let text = EditorSession.editing(id)?.readerTextView {
            text.insertText(rest, replacementRange: NSRange(location: (text.string as NSString).length, length: 0))
        }
    case "undo": if let id = model.shownNote(model.selection)?.id { EditorSession.editing(id)?.readerTextView?.undoManager?.undo() }
    case "set":
        let parts = rest.split(separator: "=", maxSplits: 1).map(String.init)
        if let id = model.shownNote(model.selection)?.id, let session = EditorSession.editing(id), let own = session.frontmatter {
            session.setProperty(parts[0], to: [parts[1]], isList: parts[0] != "date", order: model.store.expectedProperties(of: own).order)
        }
    case "head":
        if let id = model.shownNote(model.selection)?.id, let session = EditorSession.editing(id), let text = session.text {
            Trace.mark("head of \(id): \(text.prefix(260).replacingOccurrences(of: "\n", with: "⏎")) … \(text.suffix(30).replacingOccurrences(of: "\n", with: "⏎"))")
            if let own = session.frontmatter {
                let expected = model.store.expectedProperties(of: own)
                Trace.mark("chips \(PropertyChips(own, title: session.note.title, order: expected.order, prompts: expected.prompts).chips.map { ($0.isPrompt ? "+" : "") + $0.key })")
            }
        }
    default: break
    }
}
#endif
