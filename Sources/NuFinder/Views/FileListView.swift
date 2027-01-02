import AppKit
import SwiftUI

struct FileListView: View {
    @EnvironmentObject private var browser: BrowserModel
    @EnvironmentObject private var paneFocus: PaneFocusCoordinator // Fork
    @State private var activatingURL: URL?
    @State private var springOpenTask: Task<Void, Never>?
    @State private var typeSelectionBuffer = ""
    @State private var typeSelectionResetTask: Task<Void, Never>?
    @State private var tileFrameBox = TileFrameBox() // Fork: guardarlas en @State redibujaba todo en cada fotograma de scroll
    @State private var tileFramesState: [URL: CGRect] = [:]
    private var tileFrames: [URL: CGRect] {
        get { SmoothScrolling.isEnabled ? tileFrameBox.frames : tileFramesState }
        nonmutating set { if SmoothScrolling.isEnabled { tileFrameBox.frames = newValue } else { tileFramesState = newValue } }
    }
    @State private var marquee = MarqueeBox() // Fork: moverlo no redibuja los archivos
    @State private var marqueeShown: Set<URL> = []
    @State private var marqueeBaseSelection: Set<URL> = []
    @State private var isMarqueeSelecting = false
    @State private var marqueeAddsToSelection = false
    // Fork: desplazamiento automático al seleccionar arrastrando
    @State private var autoScroller = MarqueeAutoScroller()
    @State private var imageResizeURLs: [URL] = []
    @State private var showsImageResize = false
    @AppStorage(ItemHitAreaSettings.compactKey) private var compactHitArea = true // Fork
    @AppStorage(ListColumnSettings.showsCreatedKey) private var showsCreatedColumn = false // Fork
    @AppStorage(AddedDate.columnKey) private var showsAddedColumn = false // Fork
    @AppStorage(ItemHitAreaSettings.spacingKey) private var gridSpacing = ItemHitAreaSettings.defaultSpacing // Fork
    @AppStorage(ContextMenuSettings.hiddenKey) private var hiddenMenuOptions = "" // Fork
    @AppStorage(ContextMenuSettings.orderKey) private var menuOrder = "" // Fork
    @State private var hoveredURL: URL? // Fork: preselección al pasar el ratón
    @State private var hover = HoverTracker() // Fork: preselección sin redibujar toda la vista
    @AppStorage(BehaviorSettings.iconSizeKey) private var globalIconSize = BehaviorSettings.defaultIconSize // Fork
    @ObservedObject private var folderViews = FolderViewStore.shared // Fork: tamaño de iconos por carpeta
    private var iconSize: Double { WindowsFolderViews.iconSize(for: browser) ?? globalIconSize } // Fork
    private func menu(_ option: ContextMenuOption, _ item: FileItem? = nil) -> Bool { ContextMenuSettings.isVisible(option, scope: item.map(ContextMenuScope.of) ?? .background, in: hiddenMenuOptions) } // Fork

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        Group {
            if browser.viewMode == .list {
                listView.revealScroll(browser) // Fork: archivo mostrado desde otra app, a la vista
            } else {
                tileView
            }
        }
        .onKeyPress { press in
            guard browser.renameTarget == nil else { return .ignored } // Fork: mientras se renombra, las letras son del campo
            guard press.modifiers.isEmpty,
                  press.characters.count == 1,
                  let character = press.characters.first,
                  character.isLetter || character.isNumber else {
                return .ignored
            }
            typeSelectionBuffer.append(character.lowercased())
            if let match = WindowsSelection.typeAhead(typeSelectionBuffer, in: browser.displayedItems, selection: browser.selection) ?? browser.displayedItems.first(where: { // Fork: la misma letra va pasando de uno en uno
                $0.name.lowercased().hasPrefix(typeSelectionBuffer)
            }) {
                browser.select(match.url)
            }
            typeSelectionResetTask?.cancel()
            typeSelectionResetTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(750))
                guard !Task.isCancelled else { return }
                typeSelectionBuffer = ""
            }
            return .handled
        }
        .onChange(of: browser.selection) { _, _ in
            browser.requestAddressBlur()
        }
        .sheet(isPresented: $showsImageResize) {
            ImageResizeView(urls: imageResizeURLs)
                .environmentObject(browser)
        }
    }

    private var listView: some View {
        Table(browser.displayedItems, selection: $browser.selection, sortOrder: browser.columnSortOrder) { // Fork: ordenar con clic en la columna
            TableColumn("Name", sortUsing: ColumnSortComparator(field: .name)) { item in
                HStack(spacing: 8) {
                    FileThumbnailView(item: item, size: 22)
                    if browser.renameTarget == item.url {
                        RenameField(item: item)
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).lineLimit(1)
                            if !browser.searchText.isEmpty && browser.searchScope != .folder {
                                Text(resultLocation(for: item.url))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    if browser.selection.contains(item.url) && isCut(item.url) {
                        Image(systemName: "scissors")
                            .foregroundStyle(.secondary)
                    }
                    GitStatusBadge(url: item.url)
                    CloudStatusBadge(url: item.url) // Fork
                }
                .frame(maxWidth: compactHitArea ? nil : .infinity, alignment: .leading)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(ListRowHighlight.isOn ? .clear : selectionColor(for: item.url)) // Fork: en gris y con contorno, la fila entera
                }
                .background { HoverFill(tracker: hover, url: item.url, active: !ListRowHighlight.isOn && SmoothScrolling.isEnabled && selectionColor(for: item.url) == .clear, cornerRadius: 5) } // Fork
                .scaleEffect(activatingURL == item.url ? 0.985 : 1)
                .animation(.easeOut(duration: 0.1), value: activatingURL)
                .contentShape(Rectangle())
                .onDrag { dragPayload(for: item.url).itemProvider() } preview: { // Fork: ruta original, sin copias en Caches
                    Label(item.name, systemImage: item.isDirectory ? "folder" : "doc")
                        .padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                // Fork: con la zona compacta solo se arrastra desde el icono y el nombre,
                // pero el clic derecho (Cortar, Copiar…) funciona en toda la celda.
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onRightMouseDown { selectForContextMenu(item.url) } // Fork
                .onHover { trackHover(item.url, $0) } // Fork
                .instantFileDrop(enabled: item.isDirectory, destination: item.url) { urls in // Fork: todas las rutas al instante
                    moveDroppedItems(urls, to: item.url)
                } isTargeted: { targeted in
                    if targeted && item.isDirectory {
                        browser.selection = [item.url]
                    }
                    scheduleSpringOpen(item, targeted: targeted)
                }
                .onTapGesture(count: 1) {
                    select(item.url)
                }
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        activate(item)
                    }
                )
                .contextMenu { DeferredMenu { contextMenu(for: item) } }
            }
            .width(min: 220, ideal: 360)

            if browser.showsKindColumn {
                TableColumn("Kind", sortUsing: ColumnSortComparator(field: .kind)) { item in
                    Text(KindColumn.text(for: item)) // Fork: con la extensión delante
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: ColumnsToRight.alignment) // Fork
                        .contentShape(Rectangle())
                        .contextMenu { DeferredMenu { contextMenu(for: item) } }
                }
                .width(min: KindColumn.width().min, ideal: KindColumn.width().ideal, max: KindColumn.width().max) // Fork: estrecha si solo es la extensión
            }

            if browser.showsSizeColumn {
                TableColumn("Size", sortUsing: ColumnSortComparator(field: .size)) { item in
                    Group {
                        if item.isDirectory {
                            FolderSizeText(item: item)
                        } else {
                            Text(Self.byteFormatter.string(fromByteCount: item.size))
                        }
                    }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .contentShape(Rectangle())
                        .contextMenu { DeferredMenu { contextMenu(for: item) } }
                }
                .width(min: ColumnsToRight.sizeWidth.min, ideal: ColumnsToRight.sizeWidth.ideal, max: ColumnsToRight.sizeWidth.max) // Fork
            }

            if browser.showsModifiedColumn {
                TableColumn("Date Modified", sortUsing: ColumnSortComparator(field: .modified)) { item in
                    if let modified = item.modified {
                        Text(modified, format: .dateTime.year().month().day().hour().minute())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: ColumnsToRight.alignment) // Fork
                            .contentShape(Rectangle())
                            .contextMenu { DeferredMenu { contextMenu(for: item) } }
                    } else {
                        Text("—")
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: ColumnsToRight.alignment) // Fork
                            .contentShape(Rectangle())
                            .contextMenu { DeferredMenu { contextMenu(for: item) } }
                    }
                }
                .width(min: ColumnsToRight.dateWidth.min, ideal: ColumnsToRight.dateWidth.ideal, max: ColumnsToRight.dateWidth.max) // Fork
            }

            // Fork: columna «Fecha de creación» (Ver → Columnas)
            if showsCreatedColumn {
                TableColumn("Date Created", sortUsing: ColumnSortComparator(field: .created)) { item in
                    Group {
                        if let created = item.created {
                            Text(created, format: .dateTime.year().month().day().hour().minute())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("—").foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: ColumnsToRight.alignment) // Fork
                    .contentShape(Rectangle())
                    .contextMenu { DeferredMenu { contextMenu(for: item) } }
                }
                .width(min: ColumnsToRight.dateWidth.min, ideal: ColumnsToRight.dateWidth.ideal, max: ColumnsToRight.dateWidth.max) // Fork
            }

            // Fork: columna «Fecha en que se añadió» (Ver → Columnas, o al ordenar por ella)
            if AddedDate.showsColumn(always: showsAddedColumn, browser.sortCriteria) {
                TableColumn("Date Added", sortUsing: ColumnSortComparator(field: .added)) { item in
                    Group {
                        if let added = item.added {
                            Text(added, format: .dateTime.year().month().day().hour().minute())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("—").foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: ColumnsToRight.alignment) // Fork
                    .contentShape(Rectangle())
                    .contextMenu { DeferredMenu { contextMenu(for: item) } }
                }
                .width(min: ColumnsToRight.dateWidth.min, ideal: ColumnsToRight.dateWidth.ideal, max: ColumnsToRight.dateWidth.max) // Fork
            }
        }
        .tableMiddleClick { row in if browser.displayedItems.indices.contains(row) { MiddleClick.itemClicked(browser.displayedItems[row], in: browser) } } // Fork: rueda
        .tableSelectionSync(browser) // Fork: una sola selección (toda la fila)
        .columnsToRight() // Fork: el nombre ocupa lo que sobra
        .listRowHighlight { row in browser.displayedItems.indices.contains(row) && browser.selection.contains(browser.displayedItems[row].url) } // Fork: gris y contorno
        // Fork: recuadro de selección al arrastrar desde una zona vacía, como en Windows.
        .tableMarquee(onSelect: { rows in
            let items = browser.displayedItems
            let next = Set(rows.filter(items.indices.contains).map { items[$0].url })
            if next != browser.selection { browser.selection = next } // Fork: avisar sin cambios redibujaba todo
        }, current: {
            let items = browser.displayedItems
            return Set(items.indices.filter { browser.selection.contains(items[$0].url) })
        }, name: { row in browser.displayedItems.indices.contains(row) ? browser.displayedItems[row].name : nil }, // Fork: junto al nombre también es vacío
           onOpen: { row in if browser.displayedItems.indices.contains(row) { activate(browser.displayedItems[row]) } }, // Fork: doble clic en el hueco
           onPress: { paneFocus.activate(browser) }) // Fork: este panel pasa a ser el activo
        .onKeyPress(.return) {
            guard browser.renameTarget == nil else { return .ignored } // Fork: Intro termina el renombrado
            guard let selectedURL = browser.selection.first,
                  browser.displayedItems.contains(where: { $0.url == selectedURL }) else {
                return .ignored
            }
            browser.renameTarget = selectedURL
            return .handled
        }
        .onKeyPress(.space) {
            guard browser.renameTarget == nil else { return .ignored } // Fork: el espacio es del campo al renombrar
            guard !browser.selection.isEmpty else { return .ignored }
            QuickLookService.shared.show(Array(browser.selection))
            return .handled
        }
        .contextMenu {
            // Fork: el orden y lo visible vienen de Ajustes → Menú contextual.
            let options = ContextMenuSettings.order(.background, in: menuOrder).filter { menu($0) }
            ForEach(Array(options.enumerated()), id: \.element) { index, option in
                if index > 0 && option.startsGroup { Divider() }
                backgroundMenuEntry(option)
            }
        }
        .instantFileDrop(destination: browser.currentURL) { urls in moveDroppedItems(urls, to: browser.currentURL) } // Fork: todas las rutas al instante
        .overlay {
            if browser.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            } else if browser.displayedItems.isEmpty {
                ContentUnavailableView(
                    browser.searchText.isEmpty ? String(localized: "Empty Folder") : String(localized: "No Matches"),
                    systemImage: browser.searchText.isEmpty ? "folder" : "magnifyingglass",
                    description: Text(browser.searchText.isEmpty
                                      ? String(localized: "Right-click to create a new file.")
                                      : String(localized: "Try a different name or search mode."))
                )
            }
        }
    }

    private var tileView: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(
                    .adaptive(minimum: browser.viewMode == .icons ? iconSize + 49 : 220),
                    spacing: gridSpacing,
                    alignment: .top // Fork: con un nombre de dos líneas, los demás iconos de la fila quedaban más abajo
                )],
                spacing: gridSpacing
            ) {
                ForEach(WindowsGroups.groups(browser.displayedItems, by: WindowsGroups.field(for: browser))) { group in // Fork: «Agrupar por», como Windows
                    Section { ForEach(group.items) { item in tile(for: item) } } header: { if !group.title.isEmpty { FileGroupHeader(group: group) } }
                }
            }
            .padding(10)
            .background(ScrollViewFinder(scroller: autoScroller))
            .revealScroll(browser) // Fork: archivo mostrado desde otra app, a la vista
        }
        .coordinateSpace(name: "fileTilePane")
        .onPreferenceChange(TileFramePreferenceKey.self) { frames in
            tileFrames = frames
            WindowsGrid.remember(frames, for: browser) // Fork: flechas sin depender del foco
            if isMarqueeSelecting { rememberContentFrames(frames) }
        }
        .simultaneousGesture(blankAreaTapGesture)
        .simultaneousGesture(marqueeSelectionGesture)
        .overlay(alignment: .topLeading) { MarqueeRectangle(box: marquee) } // Fork
        .instantFileDrop(destination: browser.currentURL) { urls in moveDroppedItems(urls, to: browser.currentURL) } // Fork: todas las rutas al instante
        .contextMenu {
            // Fork: el orden y lo visible vienen de Ajustes → Menú contextual.
            let options = ContextMenuSettings.order(.background, in: menuOrder).filter { menu($0) }
            ForEach(Array(options.enumerated()), id: \.element) { index, option in
                if index > 0 && option.startsGroup { Divider() }
                backgroundMenuEntry(option)
            }
        }
        .onMoveCommand { direction in
            moveKeyboardSelection(direction)
        }
        .onKeyPress(.return) {
            guard browser.renameTarget == nil else { return .ignored } // Fork: Intro termina el renombrado
            guard let url = browser.selection.first,
                  browser.displayedItems.contains(where: { $0.url == url }) else {
                return .ignored
            }
            browser.renameTarget = url
            return .handled
        }
        .overlay {
            if browser.isLoading {
                ProgressView()
            } else if browser.displayedItems.isEmpty {
                ContentUnavailableView(
                    browser.searchText.isEmpty ? String(localized: "Empty Folder") : String(localized: "No Matches"),
                    systemImage: browser.searchText.isEmpty ? "folder" : "magnifyingglass"
                )
            }
        }
    }

    private func tile(for item: FileItem) -> some View {
        HitTile(enabled: compactHitArea, onParts: { tileFrameBox.parts[item.url] = $0 }) { area in // Fork
            tileLabel(for: item)
                .padding(7)
                .background { SelectionFill(marquee: MarqueeSelection.of(browser), url: item.url, selected: browser.selection.contains(item.url), normal: selectionColor(for: item.url)) } // Fork
                .background { HoverFill(tracker: hover, url: item.url, active: SmoothScrolling.isEnabled && selectionColor(for: item.url) == .clear, cornerRadius: 7) } // Fork
                .onRightMouseDown(in: area) { selectForContextMenu(item.url) } // Fork
                .onContinuousHover { phase in // Fork: preselección solo sobre icono y nombre
                    if case .active(let point) = phase { trackHover(item.url, area.contains(point)) } else { trackHover(item.url, false) }
                }
                .onMiddleClick(in: area) { MiddleClick.itemClicked(item, in: browser) } // Fork: rueda = abrir en ventana nueva
                .modifier(TileFrameReporter(url: item.url))
                .contentShape(area) // Fork: la selección se dibuja en toda la celda; el clic, no
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(item.name), \(item.kind)")
                .accessibilityAddTraits(browser.selection.contains(item.url) ? .isSelected : [])
                .onTapGesture { select(item.url) }
                .simultaneousGesture(TapGesture(count: 2).onEnded { activate(item) })
                .onDrag { dragPayload(for: item.url).itemProvider() } // Fork: ruta original, sin copias en Caches
                .instantFileDrop(enabled: item.isDirectory, destination: item.url) { urls in // Fork: todas las rutas al instante
                    moveDroppedItems(urls, to: item.url)
                } isTargeted: { targeted in
                    scheduleSpringOpen(item, targeted: targeted)
                }
                .contextMenu { DeferredMenu { contextMenu(for: item) } }
        }
    }

    @ViewBuilder
    private func tileLabel(for item: FileItem) -> some View {
        if browser.viewMode == .icons {
            VStack(spacing: 7) {
                FileThumbnailView(item: item, size: iconSize).hitPart() // Fork
                if browser.renameTarget == item.url {
                    RenameField(item: item, wraps: RenameBox.isOn()) // Fork: nombre entero, en varias líneas
                        .multilineTextAlignment(.center)
                        .hitPart()
                } else {
                    Text(item.name)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .hitPart() // Fork
                }
                GitStatusBadge(url: item.url)
                CloudStatusBadge(url: item.url) // Fork
            }
            .frame(maxWidth: compactHitArea ? iconSize + 36 : .infinity, minHeight: iconSize + 26)
        } else {
            HStack(spacing: 8) {
                FileThumbnailView(item: item, size: 24).hitPart() // Fork
                if browser.renameTarget == item.url {
                    RenameField(item: item).hitPart()
                } else {
                    Text(item.name).lineLimit(1).hitPart()
                }
                GitStatusBadge(url: item.url)
                CloudStatusBadge(url: item.url) // Fork
                if !compactHitArea { Spacer() }
            }
            .frame(maxWidth: compactHitArea ? nil : .infinity, alignment: .leading)
        }
    }

    @EnvironmentObject private var operationManager: FileOperationManager

    private func isCut(_ url: URL) -> Bool {
        browser.cutItems.contains(url)
    }

    private func selectionColor(for url: URL) -> Color {
        if activatingURL == url {
            return Color.accentColor.opacity(0.42)
        }
        if browser.selection.contains(url) {
            return Color.accentColor.opacity(0.22)
        }
        if hoveredURL == url && !SmoothScrolling.isEnabled { return ListRowHighlight.hover } // Fork: preselección
        return .clear
    }

    // Fork: clic derecho como en Windows y preselección al pasar el ratón.
    private func selectForContextMenu(_ url: URL) {
        let next = RightClickSelection.selection(afterRightClickOn: url, current: browser.selection)
        if next != browser.selection { browser.selection = next }
    }

    private func trackHover(_ url: URL, _ inside: Bool) {
        if SmoothScrolling.isEnabled { hover.set(url, inside: inside); return }
        if inside { hoveredURL = url } else if hoveredURL == url { hoveredURL = nil }
    }

    private func select(_ url: URL) {
        browser.requestAddressBlur()
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        browser.select(
            url,
            command: modifiers.contains(.command),
            shift: modifiers.contains(.shift)
        )
    }

    private var marqueeSelectionGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("fileTilePane"))
            .onChanged { value in
                if !isMarqueeSelecting {
                    // A drag that begins on a file belongs to that file's existing
                    // drag-and-drop gesture. Marquee selection starts in empty space.
                    guard !isOnItem(value.startLocation) else { // Fork
                        return
                    }
                    isMarqueeSelecting = true
                    browser.requestAddressBlur()
                    browser.beginMarqueeSelection()
                    marqueeBaseSelection = browser.selection
                    marqueeAddsToSelection =
                        NSApp.currentEvent?.modifierFlags.contains(.command) == true
                    // Fork: la selección se calcula en coordenadas del contenido para seguir
                    // funcionando mientras la vista se desplaza sola.
                    marquee.contentFrames = [:]
                    marqueeShown = Set(browser.displayedItems.map(\.url)) // Fork: una vez, no en cada movimiento
                    rememberContentFrames(tileFrames)
                    marquee.start = CGPoint(x: value.startLocation.x,
                                                    y: value.startLocation.y + autoScroller.offsetY)
                    autoScroller.onScroll = { updateMarquee() }
                }

                marquee.pointer = value.location
                updateMarquee()
                autoScroller.update(pointerY: value.location.y)
            }
            .onEnded { _ in
                autoScroller.stop()
                autoScroller.onScroll = nil
                marquee.contentFrames = [:]
                marquee.rect = nil
                marqueeBaseSelection.removeAll()
                isMarqueeSelecting = false
                marqueeAddsToSelection = false
                MarqueeSelection.of(browser).commit(to: browser) // Fork
                browser.endMarqueeSelection()
            }
    }

    /// Fork: guarda los marcos de los iconos en coordenadas del contenido.
    private func rememberContentFrames(_ frames: [URL: CGRect]) {
        let offset = autoScroller.offsetY
        for (url, frame) in frames {
            let hit = hitRects(url, tile: frame) // Fork: el recuadro toca el icono o el nombre
            marquee.contentFrames[url] = (compactHitArea ? hit.reduce(hit[0]) { $0.union($1) } : frame).offsetBy(dx: 0, dy: offset)
        }
    }

    /// Fork: recalcula el rectángulo de selección (también mientras se desplaza sola).
    private func updateMarquee() {
        guard isMarqueeSelecting else { return }
        let offset = autoScroller.offsetY
        rememberContentFrames(tileFrames)
        let current = CGPoint(x: marquee.pointer.x, y: marquee.pointer.y + offset)
        let rect = TableMarquee.box(from: marquee.start, to: current) // Fork: recto en vertical también toca
        let visible = rect.offsetBy(dx: 0, dy: -offset)
        let height = autoScroller.viewportHeight
        let clipped = height > 0
            ? visible.intersection(CGRect(x: -10_000, y: 0, width: 20_000, height: height))
            : visible
        marquee.rect = clipped.isNull ? .zero : clipped
        let enclosed = Set(marquee.contentFrames.compactMap { url, frame in
            marqueeShown.contains(url) && frame.intersects(rect) ? url : nil
        })
        // Fork: mientras se arrastra solo se pintan los archivos; la selección se aplica al soltar.
        MarqueeSelection.of(browser).show(marqueeAddsToSelection ? marqueeBaseSelection.union(enclosed) : enclosed)
    }

    // Fork: lo que ocupa cada elemento para el ratón, en coordenadas del panel.
    private func hitRects(_ url: URL, tile: CGRect) -> [CGRect] {
        guard compactHitArea, let parts = tileFrameBox.parts[url], !parts.isEmpty else { return [tile.insetBy(dx: -2, dy: -2)] }
        let margin = TightHitArea.margin
        return parts.map { $0.offsetBy(dx: tile.minX, dy: tile.minY).insetBy(dx: -margin, dy: -margin) }
    }

    private func isOnItem(_ point: CGPoint) -> Bool {
        tileFrames.contains { url, tile in hitRects(url, tile: tile).contains { $0.contains(point) } }
    }

    private var blankAreaTapGesture: some Gesture {
        SpatialTapGesture(coordinateSpace: .named("fileTilePane"))
            .onEnded { value in
                guard NSApp.currentEvent?.modifierFlags.intersection([.command, .shift]).isEmpty != false,
                      !isOnItem(value.location) else { // Fork
                    return
                }
                browser.clearSelection()
                browser.requestAddressBlur()
            }
    }

    private func activate(_ item: FileItem) {
        guard activatingURL == nil else { return }
        browser.selection = [item.url]
        activatingURL = item.url
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(130))
            browser.open(item)
            activatingURL = nil
        }
    }

    private func scheduleSpringOpen(_ item: FileItem, targeted: Bool) {
        springOpenTask?.cancel()
        guard targeted, PackageOpen.isFolder(item) else { return } // Fork: no entrar en una app al arrastrar encima
        springOpenTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            browser.navigate(to: item.url)
        }
    }

    private func moveDroppedItems(_ urls: [URL], to destination: URL) {
        if WindowsDrop.openWithApp(urls, destination: destination) { return } // Fork: soltar en una app la abre con ella
        let shouldMove = !DragCopy.isCopy(urls, to: destination) // Fork: ⌥ o ⇧ copian
        let movable = urls.filter {
            (!shouldMove || $0.standardizedFileURL.deletingLastPathComponent() != destination.standardizedFileURL) &&
            $0.standardizedFileURL != destination.standardizedFileURL
        }
        guard !movable.isEmpty else { return }
        Task {
            await browser.transfer(
                sources: movable,
                destination: destination,
                move: shouldMove,
                operations: operationManager
            )
        }
    }

    private func dragPayload(for url: URL) -> FileDragPayload {
        let urls = browser.selection.contains(url) && browser.selection.count > 1
            ? browser.displayedItems.map(\.url).filter(browser.selection.contains)
            : [url]
        return FileDragPayload(urls: urls)
    }

    private func moveKeyboardSelection(_ direction: MoveCommandDirection) {
        if WindowsGrid.move(direction, frames: tileFrames, in: browser) { return } // Fork: columnas reales y ⇧ amplía
        let items = browser.displayedItems
        guard !items.isEmpty else { return }
        let current = browser.selection.first.flatMap { url in
            items.firstIndex { $0.url == url }
        } ?? 0
        let columnEstimate = browser.viewMode == .icons ? 6 : 3
        let delta: Int
        switch direction {
        case .left: delta = -1
        case .right: delta = 1
        case .up: delta = -columnEstimate
        case .down: delta = columnEstimate
        @unknown default: delta = 0
        }
        let next = min(max(0, current + delta), items.count - 1)
        browser.select(items[next].url)
    }

    @ViewBuilder
    private func contextMenu(for item: FileItem) -> some View {
        // Fork: el orden y lo visible vienen de Ajustes → Menú contextual.
        let options = ContextMenuSettings.order(ContextMenuScope.of(item), in: menuOrder).filter { menu($0, item) && CloudStatus.menuAllows($0, item.url) }
        ForEach(Array(options.enumerated()), id: \.element) { index, option in
            if index > 0 && option.startsGroup { Divider() }
            itemMenuEntry(option, item)
        }
    }

    // Fork: cada opción del menú contextual por separado, para poder ordenarlas y ocultarlas.
    @ViewBuilder
    private func itemMenuEntry(_ option: ContextMenuOption, _ item: FileItem) -> some View {
        switch option {
        case .open:
            Button("Open") { browser.open(item) }
        case .openFileLocation: // Fork: en resultados de búsqueda, su carpeta con el archivo seleccionado
            if !browser.searchText.isEmpty { Button("Open file location") { WindowsSelection.openLocation(of: item.url, in: browser) } }
        case .openInNewTab:
            Button("Open in New Tab") { browser.newTab(at: item.url) }
        case .openInNewWindow:
            Button("Open in New Window") { WindowService.open(at: item.url) }
        case .showPackageContents:
            if PackageOpen.isPackage(item.url) { // Fork: también si es un enlace (Safari)
                Button("Show Package Contents") { browser.navigate(to: item.url) }
            }
        case .quickLook:
            Button("Quick Look") {
                QuickLookService.shared.show(browser.selection.isEmpty ? [item.url] : Array(browser.selection))
            }
        case .getInfo:
            Button("Get Info") {
                if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                browser.showInfoForSelection()
            }
        case .revealInFinder:
            Button("Reveal in Finder") {
                if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                browser.revealSelectionInFinder()
            }
        case .openWith:
            Menu("Open With") {
                ForEach(FileActionService.openWithApplications(for: item.url), id: \.self) { application in
                    Button(application.deletingPathExtension().lastPathComponent) {
                        NSWorkspace.shared.open(
                            [item.url],
                            withApplicationAt: application,
                            configuration: NSWorkspace.OpenConfiguration()
                        )
                    }
                }
                Button("Choose another app…") { WindowsOpen.choose(for: item.url) } // Fork: como Windows, con «Usar siempre»
                Divider()
                Menu("Always Open With") {
                    ForEach(FileActionService.openWithApplications(for: item.url), id: \.self) { application in
                        Button(application.deletingPathExtension().lastPathComponent) {
                            Task {
                                do {
                                    try await FileActionService.setDefaultApplication(application, for: item.url)
                                } catch {
                                    browser.errorMessage = String(localized: "Couldn’t change the default app: \(error.localizedDescription)")
                                }
                            }
                        }
                    }
                }
            }
        case .share:
            ShareLink(items: browser.selection.isEmpty ? [item.url] : Array(browser.selection))
        case .imageActions:
            if item.isImage {
                Menu("Image Actions") {
                    Button("Rotate Left") {
                        performImageAction(item) { try ImageActionService.rotate($0, direction: .left) }
                    }
                    Button("Rotate Right") {
                        performImageAction(item) { try ImageActionService.rotate($0, direction: .right) }
                    }
                    Button("Resize Copies…") {
                        imageResizeURLs = selectedImages(including: item)
                        showsImageResize = true
                    }
                    Menu("Convert Copies") {
                        Button("PNG") {
                            performImageAction(item) { try ImageActionService.convert($0, to: .png) }
                        }
                        Button("JPEG") {
                            performImageAction(item) { try ImageActionService.convert($0, to: .jpeg) }
                        }
                    }
                }
            }
        case .favorite:
            FavoriteMenuItem(url: item.url)
        case .openInTerminal:
            if item.isDirectory {
                Button("Open in Terminal") { TerminalService.open(at: item.url) }
            } else {
                Button("Open in Terminal") { // Fork: mismo nombre en todos los menús («Abrir terminal aquí»)
                    TerminalService.open(at: item.url.deletingLastPathComponent())
                }
            }
        case .cut:
            Button("Cut") {
                browser.selection.insert(item.url)
                browser.cutSelection()
            }
        case .copy:
            Button("Copy") {
                browser.selection.insert(item.url)
                browser.copySelection()
            }
        case .paste:
            Button(item.isDirectory ? "Paste into Folder" : "Paste") {
                Task { await browser.paste(into: item.isDirectory ? item.url : browser.currentURL, operations: operationManager) }
            }
            .disabled(!browser.canPaste)
        case .duplicate:
            Button("Duplicate") {
                if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                Task { await browser.duplicateSelection(using: operationManager) }
            }
        case .compress:
            Button("Compress to ZIP") {
                if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                browser.createArchiveFromSelection()
            }
        case .extract:
            if ArchiveService.isArchive(item.url) {
                Button("Extract Here") {
                    browser.selection = [item.url]
                    browser.extractSelectedArchives()
                }
            }
        case .copyPath:
            Button("Copy Path") {
                FileActionService.copyPaths(browser.selection.isEmpty ? [item.url] : Array(browser.selection))
            }
        case .copyFilename:
            Button("Copy Filename") {
                FileActionService.copyNames(browser.selection.isEmpty ? [item.url] : Array(browser.selection))
            }
        case .copyFileURL:
            Button("Copy File URL") {
                FileActionService.copyPaths(
                    browser.selection.isEmpty ? [item.url] : Array(browser.selection),
                    asFileURLs: true
                )
            }
        case .calculateSize:
            Button("Calculate Size") {
                if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                browser.calculateSelectedSizes()
            }
        case .cloudDownload: // Fork
            Button("Download Now") { CloudStatus.download(browser.selection.contains(item.url) ? Array(browser.selection) : [item.url]) }
        case .cloudEvict: // Fork
            Button("Remove Download") { CloudStatus.evict(browser.selection.contains(item.url) ? Array(browser.selection) : [item.url]) }
        case .checksums:
            Menu("Calculate Checksums") {
                ForEach(ChecksumAlgorithm.allCases) { algorithm in
                    Button(algorithm.rawValue) {
                        if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                        browser.calculateChecksums(algorithms: [algorithm])
                    }
                }
                Divider()
                Button("All Checksums") {
                    if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                    browser.calculateChecksums(algorithms: ChecksumAlgorithm.allCases)
                }
            }
        case .batchRename:
            Button("Batch Rename…") {
                if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                browser.showsBatchRenamePrompt = true
            }
        case .symbolicLink:
            Button("Create Symbolic Link") {
                if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                browser.createSymbolicLinks()
            }
        case .alias:
            Button("Create Alias") {
                if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                browser.createAliases()
            }
        case .tags:
            Button("Tags…") {
                if !browser.selection.contains(item.url) { browser.selection = [item.url] }
                browser.tagText = ""
                browser.showsTagPrompt = true
            }
        case .compare:
            if browser.selection.count == 2 && browser.selection.allSatisfy({
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }) {
                Button("Compare Files") {
                    do { try FileActionService.compare(Array(browser.selection)) }
                    catch { browser.errorMessage = String(localized: "Couldn’t open the comparison tool: \(error.localizedDescription)") }
                }
            }
        case .rename:
            Button("Rename") {
                browser.selection = [item.url]
                browser.renameTarget = item.url
            }
        case .trash:
            Button("Move to Trash", role: .destructive) {
                if !browser.selection.contains(item.url) {
                    browser.selection = [item.url]
                }
                browser.moveSelectionToTrash()
            }
        case .newFolder:
            Button("New Folder…") { browser.showsNewFolderPrompt = true }
        case .newFile:
            Button("New File…") { browser.requestNewFile() }
        case .newFromTemplate:
            Menu("New from Template") {
                ForEach(TemplateService.templates) { template in
                    Button(template.name) { browser.createFile(from: template) }
                }
            }
        default:
            EmptyView()
        }
    }

    // Fork: cada opción del menú contextual por separado, para poder ordenarlas y ocultarlas.
    @ViewBuilder
    private func backgroundMenuEntry(_ option: ContextMenuOption) -> some View {
        switch option {
        case .bgNewFolder:
            Button("New Folder…") { browser.showsNewFolderPrompt = true }
        case .bgNewFile:
            Button("New File…") { browser.requestNewFile() }
        case .bgNewFromTemplate:
            Menu("New from Template") {
                ForEach(TemplateService.templates) { template in
                    Button(template.name) { browser.createFile(from: template) }
                }
            }
        case .bgOpenInTerminal:
            Button("Open in Terminal") { TerminalService.open(at: browser.currentURL) }
        case .bgRevealInFinder:
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([browser.currentURL])
            }
        case .bgCopyFolderPath:
            Button("Copy Folder Path") {
                FileActionService.copyPaths([browser.currentURL])
            }
        case .bgPaste:
            Button("Paste") {
                // The menu action uses the same real move/copy pipeline as ⌘V.
                Task {
                    await browser.paste(into: browser.currentURL, operations: operationManager)
                }
            }
            .disabled(!browser.canPaste)
        case .bgPasteAs:
            Menu("Paste As") {
                Button("Alias") { browser.pasteAsLinks(into: browser.currentURL, symbolic: false) }
                Button("Symbolic Link") { browser.pasteAsLinks(into: browser.currentURL, symbolic: true) }
            }
            .disabled(!browser.canPaste)
        case .bgHiddenFiles:
            Button(browser.showsHiddenFiles ? String(localized: "Hide Hidden Files") : String(localized: "Show Hidden Files")) {
                browser.toggleHiddenFiles()
            }
        case .bgRevealHidden:
            if !browser.showsHiddenFiles {
                Button("Reveal Hidden Files for 30 Seconds") {
                    browser.showHiddenFilesTemporarily()
                }
            }
        case .bgViewAs:
            if WindowsFolderViews.isOn() { WindowsViewSubmenu(browser: browser) } else { // Fork: «Ver ▸» con tamaños, como Windows
            Menu("View As") {
                ForEach(FileViewMode.allCases) { mode in
                    Button {
                        browser.viewMode = mode
                    } label: {
                        if browser.viewMode == mode {
                            Label(LocalizedStringKey(mode.rawValue), systemImage: "checkmark")
                        } else {
                            Text(LocalizedStringKey(mode.rawValue))
                        }
                    }
                }
            }
            }
        case .bgSortBy: // Fork: «Ordenar por» del clic derecho de Windows
            WindowsSortSubmenu(browser: browser)
            if UserDefaults.standard.bool(forKey: WindowsGroups.key) { WindowsGroupSubmenu(browser: browser) }
        case .bgReload:
            Button("Reload") { browser.reload() }
        default:
            EmptyView()
        }
    }

    private func selectedImages(including item: FileItem) -> [URL] {
        if browser.selection.contains(item.url) {
            let selected = browser.displayedItems
                .filter { browser.selection.contains($0.url) && $0.isImage }
                .map(\.url)
            if !selected.isEmpty { return selected }
        }
        return [item.url]
    }

    private func resultLocation(for url: URL) -> String {
        let parent = url.deletingLastPathComponent()
        let root: URL
        switch browser.searchScope {
        case .folder, .subfolders: root = HomePage.realFolder(browser.currentURL) // Fork
        case .home: root = FileManager.default.homeDirectoryForCurrentUser
        case .computer: return parent.path
        }
        let rootPath = root.standardizedFileURL.path
        let parentPath = parent.standardizedFileURL.path
        guard parentPath.hasPrefix(rootPath) else { return parentPath }
        let relative = String(parentPath.dropFirst(rootPath.count))
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return relative.isEmpty ? root.lastPathComponent : relative
    }

    private func performImageAction(
        _ item: FileItem,
        action: ([URL]) throws -> [URL]
    ) {
        do {
            _ = try action(selectedImages(including: item))
            browser.reload()
        } catch {
            browser.errorMessage = String(localized: "Couldn’t process the image: \(error.localizedDescription)")
        }
    }
}

private struct TileFramePreferenceKey: PreferenceKey {
    static let defaultValue: [URL: CGRect] = [:]

    static func reduce(value: inout [URL: CGRect], nextValue: () -> [URL: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct TileFrameReporter: ViewModifier {
    let url: URL

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geometry in
                Color.clear.preference(
                    key: TileFramePreferenceKey.self,
                    value: [url: geometry.frame(in: .named("fileTilePane"))]
                )
            }
        }
    }
}

private struct RenameField: View {
    @EnvironmentObject private var browser: BrowserModel
    let item: FileItem
    var wraps = false // Fork: en iconos, el nombre entero en varias líneas (`RenameBox`)
    @State private var name: String = ""
    @FocusState private var focused: Bool
    @State private var appearedAt = Date() // Fork
    @State private var hadFocus = false // Fork

    var body: some View {
        Group { if wraps { TextField("Name", text: $name, axis: .vertical).lineLimit(1...6) } else { TextField("Name", text: $name) } } // Fork
            .textFieldStyle(.plain)
            .renameBox() // Fork: recuadro visible, como Windows
            .renameOverflow(!wraps, name: name) // Fork: el recuadro crece por encima de Tipo/Tamaño, como Windows
            .autocorrectionDisabled() // Fork: sin autocorrección ni herramientas de escritura al renombrar
            .writingToolsBehavior(.disabled)
            .focused($focused)
            .onAppear {
                name = item.name
                focused = true
                appearedAt = Date() // Fork: RenameGuard
                WindowsRename.selectStem(item) // Fork: nombre sin la extensión seleccionado
                RenameOutsideClick.watch(item.url, browser: browser) // Fork: clic fuera = terminar (guardar si cambió)
                if !wraps { RenameScroll.makeScrollable() } // Fork: el texto largo se desplaza con el cursor
                if !wraps { RenameWiden.widen(name: item.name, browser: browser) } // Fork: la columna Nombre crece para ver todo el nombre, como Windows
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if !focused && name == item.name && browser.renameTarget == item.url { focused = true } } // Fork
            }
            .onSubmit { browser.rename(item.url, to: name) }
            .onChange(of: focused) { _, now in // Fork: si el foco se va al aparecer (menú que se cierra), vuelve
                if now && !hadFocus { hadFocus = true; appearedAt = Date() }
                if RenameGuard.keepsFocus, !now { switch RenameGuard.onFocusLost(stillRenaming: browser.renameTarget == item.url, byClick: RenameGuard.lostByClick(), nameChanged: name != item.name) { case .refocus: DispatchQueue.main.async { focused = true; RenameGuard.caretToEnd() }; case .commit: browser.rename(item.url, to: name); case .cancel: browser.renameTarget = nil; case .none: break } } else if RenameGuard.shouldRefocus(focused: now, appearedAt: appearedAt, nameChanged: name != item.name, stillRenaming: browser.renameTarget == item.url) { DispatchQueue.main.async { focused = true } }
            }
            .onExitCommand { browser.renameTarget = nil }
    }
}
