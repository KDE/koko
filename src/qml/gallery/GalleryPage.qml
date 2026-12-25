/*
 *  SPDX-FileCopyrightText: 2025 Oliver Beard <olib141@outlook.com>
 *
 *  SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
 */

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import QtQml.Models

import org.kde.kirigami as Kirigami
import org.kde.kirigami.actioncollection as AC
import org.kde.koko as Koko

Kirigami.ScrollablePage {
    id: page

    required property Koko.NavigationActions navigationActions
    required property Kirigami.ApplicationWindow mainWindow
    required property Koko.AbstractGalleryModel galleryModel

    readonly property Item gridViewItem: gridView

    readonly property bool isEmpty: gridView.count === 0
    readonly property bool isFolderView: galleryModel instanceof Koko.GalleryFolderModel
    readonly property bool isTrashView: isFolderView && galleryModel.path.toString().startsWith("trash:")
    readonly property bool showFileNames: Kirigami.Settings.isMobile ? (Koko.Config.showFileNamesMobile ?? false) : Koko.Config.showFileNames
    readonly property bool isBookmarked: isFolderView && Koko.Config.savedFolders.includes(galleryModel.path.toString().replace("file:///", "file:/"))

    readonly property bool canBookmark: isFolderView
                                        && !isTrashView
                                        && galleryModel.path.toString() !== ("file://" + Koko.DirModelUtils.pictures)
                                        && galleryModel.path.toString() !== ("file://" + Koko.DirModelUtils.videos)

    readonly property bool canNavigate: galleryModel instanceof Koko.AbstractNavigableGalleryModel
    readonly property bool canNavigateBackward: canNavigate && navigationIndex > 0
    readonly property bool canNavigateForward: canNavigate && navigationIndex < (navigationHistory.length - 1)

    property list<var> navigationHistory: []
    property int navigationIndex: -1

    property bool showingCollections: galleryModel.showingCollections
    property bool selectionMode: selectionModel.hasSelection

    // Highlight urls on paste or drop
    property url lastHighlightedUrl
    property var highlightedUrls: new Set()

    function highlightUrls(urls: list<url>): void {
        console.log(urls, typeof urls)
        urls.forEach(url => page.highlightedUrls.add(url));
        page.lastHighlightedUrl = urls[urls.length - 1];
        selectionModel.clearSelection();
        // Ensure no race when model is already up to date
        page.checkRowsForHighlight(null, 0, gridView.model.rowCount() - 1);
    }

    function checkRowsForHighlight(parent: var /*modelIndex*/, first: int, last: int): void {
        if (page.highlightedUrls.size === 0) {
            return;
        }

        for (let row = first; row <= last; ++row) {
            const index = gridView.model.index(row, 0);
            const url = gridView.model.data(index, AbstractGalleryModel.UrlRole);

            if (page.highlightedUrls.has(url)) {
                page.highlightedUrls.delete(url);
                selectionModel.select(index, ItemSelectionModel.Select);

                if (url === page.lastHighlightedUrl) {
                    gridView.currentIndex = row;
                    page.lastHighlightedUrl = "";
                }
            }
        }
    }

    Connections {
        target: gridView.model
        function onRowsInserted(parent: var /*modelIndex*/, first: int, last: int) {
            page.checkRowsForHighlight(parent, first, last);
        }
    }

    Component.onCompleted: {
        if (page.canNavigate) {
            page.navigationHistory = [page.galleryModel.path];
            page.navigationIndex = 0;
        }
    }

    function navigateBackward() : void {
        if (!page.canNavigate) {
            return;
        }

        if (page.navigationIndex <= 0) {
            return;
        }

        page.galleryModel.path = page.navigationHistory[--page.navigationIndex];
        gridView.currentIndex = 0;
    }

    function navigateForward() : void {
        if (!page.canNavigate) {
            return;
        }

        if (page.navigationIndex >= (page.navigationHistory.length - 1)) {
            return;
        }

        page.galleryModel.path = page.navigationHistory[++page.navigationIndex];
        gridView.currentIndex = 0;
    }

    function navigate(path, preserveHistory = true) : void {
        if (!page.canNavigate) {
            return;
        }

        if (page.galleryModel.path == path) {
            return;
        }

        if (preserveHistory) {
            let newHistory = page.navigationHistory.slice(0, ++page.navigationIndex);
            newHistory[page.navigationIndex] = path;
            page.navigationHistory = newHistory;
        } else {
            page.navigationHistory = [path];
            page.navigationIndex = 0;
        }

        page.galleryModel.path = path;
        gridView.currentIndex = 0;
    }

    // TODO: For performance reasons, selection operations need to be disabled if they need to process and store a massive number
    // of items. In the future, we could mitigate this with a custom selection model which switches to storing unselected indexes
    // when 'Select All' is used, and back on 'Deselect All'. It could be a wrapper around QItemSelectionModel with a leaner API,
    // as we only need select all, deselect all, invert, hasSelection and selectedIndexes, all in column 0.
    readonly property int disallowMassSelection: gridView.count > 1000

    property int pendingMediaViewIndex: -1;

    function openMediaViewPage(url) {
        const mediaViewPage = page.mainWindow.pageStack.layers.push(Qt.resolvedUrl("MediaViewPage.qml"), {
            navigationActions: page.navigationActions,
            mainWindow: page.mainWindow,
            gallerySortFilterProxyModel: gallerySortFilterProxyModel,
            url: url
        });

        mediaViewPage.currentIndexChanged.connect((index) => {
            page.pendingMediaViewIndex = index;
        });
    }

    Controls.ActionGroup {
        id: sortGroup
        exclusive: true
    }

    Controls.ActionGroup {
        id: sortReversedGroup
        exclusive: true
    }

    Connections {
        target: fileMenuManager

        function onFilesTrashed(urls) {
            mainWindow.showPassiveNotification(
                i18ncp("@info", "%1 item moved to trash", "%1 items moved to trash", urls.length),
                "long",
                i18nc("@action:button Undo moving items to trash", "Undo"),
                function() {
                    fileMenuManager.undoTrash(urls);
                }
            );
        }
    }

    readonly property list<QtObject> toolBarActions: [
        // Selection
        Kirigami.Action {
            id: restoreTrashAction
            icon.name: "edit-reset-symbolic"
            text: i18nc("@action:button Restore the selected media from the trash", "Restore")
            tooltip: i18nc("@info:tooltip", "Restore the selected media to their former locations")
            enabled: selectionModel.hasSelection && page.isTrashView
            visible: selectionModel.hasSelection && page.isTrashView
            onTriggered: {
                let urls = [];
                selectionModel.selectedIndexes.forEach(index => {
                    urls.push(selectionModel.model.data(index, AbstractGalleryModel.UrlRole));
                });

                Koko.DirModelUtils.restoreUrls(urls);
            }
        },

        // Sort/filter
        Kirigami.Action {
            separator: true
            visible: restoreTrashAction.visible
        },
        Kirigami.Action {
            text: i18nc("@action:button %1 is the selected sort order, e.g. Name", "Sort: %1", sortGroup.checkedAction.text)
            icon.name: "view-sort-symbolic"
            displayHint: Kirigami.DisplayHint.KeepVisible

            Kirigami.Action {
                Controls.ActionGroup.group: sortGroup
                text: i18nc("@action:inmenu An order to sort media items", "Name")
                checkable: true
                checked: gallerySortFilterProxyModel.sortMode === Koko.GallerySortFilterProxyModel.Name
                onTriggered: gallerySortFilterProxyModel.sortMode = Koko.GallerySortFilterProxyModel.Name
            }
            Kirigami.Action {
                Controls.ActionGroup.group: sortGroup
                text: i18nc("@action:inmenu An order to sort media items", "Size")
                checkable: true
                checked: gallerySortFilterProxyModel.sortMode === Koko.GallerySortFilterProxyModel.Size
                onTriggered: gallerySortFilterProxyModel.sortMode = Koko.GallerySortFilterProxyModel.Size
            }
            Kirigami.Action {
                Controls.ActionGroup.group: sortGroup
                text: i18nc("@action:inmenu An order to sort media items", "Modified")
                tooltip: i18nc("@info:tooltip An order to sort media items", "Date Modified")
                checkable: true
                checked: gallerySortFilterProxyModel.sortMode === Koko.GallerySortFilterProxyModel.Modified
                onTriggered: gallerySortFilterProxyModel.sortMode = Koko.GallerySortFilterProxyModel.Modified
            }
            Kirigami.Action {
                Controls.ActionGroup.group: sortGroup
                text: i18nc("@action:inmenu An order to sort media items", "Created")
                tooltip: i18nc("@info:tooltip An order to sort media items", "Date Created")
                checkable: true
                checked: gallerySortFilterProxyModel.sortMode === Koko.GallerySortFilterProxyModel.Created
                onTriggered: gallerySortFilterProxyModel.sortMode = Koko.GallerySortFilterProxyModel.Created
            }
            Kirigami.Action {
                Controls.ActionGroup.group: sortGroup
                text: i18nc("@action:inmenu An order to sort media items", "Accessed")
                tooltip: i18nc("@info:tooltip An order to sort media items", "Date Accessed")
                checkable: true
                checked: gallerySortFilterProxyModel.sortMode === Koko.GallerySortFilterProxyModel.Accessed
                onTriggered: gallerySortFilterProxyModel.sortMode = Koko.GallerySortFilterProxyModel.Accessed
            }
            Kirigami.Action {
                separator: true
            }
            Kirigami.Action {
                Controls.ActionGroup.group: sortReversedGroup
                text: {
                    switch (gallerySortFilterProxyModel.sortMode) {
                        default:
                            return i18nc("@action:inmenu Sort media items in ascending order", "Ascending")
                        case Koko.GallerySortFilterProxyModel.Name:
                            return i18nc("@action:inmenu Sort media items by name in ascending order", "A-Z")
                        case Koko.GallerySortFilterProxyModel.Size:
                            return i18nc("@action:inmenu Sort media items by size in ascending order", "Smallest First")
                        case Koko.GallerySortFilterProxyModel.Modified:
                        case Koko.GallerySortFilterProxyModel.Created:
                        case Koko.GallerySortFilterProxyModel.Accessed:
                            return i18nc("@action:inmenu Sort media items by date in ascending order", "Oldest First")
                    }
                }
                tooltip: i18nc("@info:tooltip Sort media items in ascending order", "Ascending")
                checkable: true
                checked: gallerySortFilterProxyModel.sortReversed === false
                onTriggered: gallerySortFilterProxyModel.sortReversed = false

            }
            Kirigami.Action {
                Controls.ActionGroup.group: sortReversedGroup
                text: {
                    switch (gallerySortFilterProxyModel.sortMode) {
                        default:
                            return i18nc("@action:inmenu Sort media items in descending order", "Descending")
                        case Koko.GallerySortFilterProxyModel.Name:
                            return i18nc("@action:inmenu Sort media items by name in descending order", "Z-A")
                        case Koko.GallerySortFilterProxyModel.Size:
                            return i18nc("@action:inmenu Sort media items by size in descending order", "Largest First")
                        case Koko.GallerySortFilterProxyModel.Modified:
                        case Koko.GallerySortFilterProxyModel.Created:
                        case Koko.GallerySortFilterProxyModel.Accessed:
                            return i18nc("@action:inmenu Sort media items by date in descending order", "Newest First")
                    }
                }
                tooltip: i18nc("@info:tooltip Sort media items in descending order", "Descending")
                checkable: true
                checked: gallerySortFilterProxyModel.sortReversed === true
                onTriggered: gallerySortFilterProxyModel.sortReversed = true

            }
        },
        Kirigami.Action {
            displayComponent: Kirigami.SearchField {
                width: Kirigami.Units.gridUnit * 10
                text: gallerySortFilterProxyModel.filterString
                onAccepted: gallerySortFilterProxyModel.filterString = text
            }
            icon.name: "search-symbolic"
            displayHint: Kirigami.DisplayHint.KeepVisible
        },
        Kirigami.Action {
            id: bookmarkAction
            icon.name: "bookmark-toolbar-symbolic"
            text: i18nc("@action:button Bookmark the current folder", "Bookmark Folder")
            tooltip: i18nc("@info:tooltip", "Bookmark the current folder")
            checkable: true
            checked: page.isBookmarked
            enabled: canBookmark
            visible: isFolderView
            displayHint: Kirigami.DisplayHint.IconOnly
            onToggled: {
                if (!(galleryModel instanceof Koko.GalleryFolderModel) || galleryModel.path == undefined) {
                    return;
                }

                if (page.isBookmarked) {
                    const index = Koko.Config.savedFolders.indexOf(galleryModel.path.toString().replace("file:///", "file:/"));
                    if (index !== -1) {
                        Koko.Config.savedFolders.splice(index, 1);
                        Koko.Config.save();
                    }
                } else {
                    Koko.Config.savedFolders.push(galleryModel.path.toString().replace("file:///", "file:/"));
                    Koko.Config.save();
                }
            }
        }
    ]

    Koko.Exiv2Extractor {
        id: exiv2Extractor
        filePath: selectionModel.selectedIndexes.length === 1
                        ? selectionModel.model.data(selectionModel.selectedIndexes[0], AbstractGalleryModel.UrlRole)
                        : ""
    }

    readonly property list<QtObject> extraHiddenUiActions: [
        Kirigami.Action {
            id: favoriteAction
            AC.ActionCollection.action: "Favorite"
            AC.ActionCollection.collection: "org.kde.koko.file"

            icon.name: exiv2Extractor.favorite ? "starred-symbolic" : "non-starred-symbolic"
            tooltip: exiv2Extractor.favorite ? i18nc("@info:tooltip", "Remove from favorites") : i18nc("@info:tooltip", "Add to favorites")
            checkable: true
            checked: exiv2Extractor.favorite
            enabled: selectionModel.selectedIndexes.length === 1 && selectionModel.model.data(selectionModel.selectedIndexes[0], AbstractGalleryModel.ItemTypeRole) === AbstractGalleryModel.Media
            visible: selectionModel.selectedIndexes.length === 1 && selectionModel.model.data(selectionModel.selectedIndexes[0], AbstractGalleryModel.ItemTypeRole) === AbstractGalleryModel.Media
            displayHint: Kirigami.DisplayHint.AlwaysHide
            onToggled: {
                exiv2Extractor.toggleFavorite(exiv2Extractor.filePath.toString().replace("file://", ""));
                // makes change immediate
                kokoProcessor.removeFile(exiv2Extractor.filePath.toString().replace("file://", ""));
                kokoProcessor.addFile(exiv2Extractor.filePath.toString().replace("file://", ""));
            }
        },
        ShareAction {
            id: shareAction
            tooltip: i18nc("@info:tooltip", "Share the selected media")
            enabled: selectionModel.hasSelection
            visible: selectionModel.hasSelection
            displayHint: Kirigami.DisplayHint.AlwaysHide
            application: page.mainWindow

            property Connections connection: Connections {
                target: selectionModel

                function onSelectionChanged() {
                    let urls = [];
                    let mimeTypes = new Set();

                    selectionModel.selectedIndexes.forEach(index => {
                        const url = selectionModel.model.data(index, AbstractGalleryModel.UrlRole);
                        const mimeType = selectionModel.model.data(index, AbstractGalleryModel.MimeTypeRole);

                        if (url) {
                            urls.push(url.toString());
                        }

                        if (mimeType) {
                            mimeTypes.add(mimeType);
                        }
                    });

                    shareAction.inputData = {
                        urls: urls,
                        mimeType: Array.from(mimeTypes)
                    };
                }
            }
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            separator: true
            visible: favoriteAction.visible
        }
    ]

    Koko.FileMenuManager {
        id: fileMenuManager

        urls: selectionModel.selectedIndexes.map(index => selectionModel.model.data(index, AbstractGalleryModel.UrlRole))
        rootUrl: page.isFolderView ? page.galleryModel.path : ""

        enabled: page.visible && page.enabled
        window: page.Window.window

        onPastedUrls: (urls) => page.highlightUrls(urls)
    }

    readonly property list<Kirigami.Action> fileMenuActions: [
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canSaveAs && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.SaveAs
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canOpenFolder && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: "OpenFolder"
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canOpenWith && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: "OpenWith"
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canCut && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.Cut
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canCopy && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.Copy
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canCopyPath && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: "CopyPath"
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canPaste && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.Paste
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canRenameFile && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.RenameFile
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canMoveToTrash && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.MoveToTrash
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canDeleteFile && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.DeleteFile
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canPrint && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.Print
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canProperties && !page.showingCollections
            visible: enabled
            AC.ActionCollection.action: "Properties"
            AC.ActionCollection.collection: "org.kde.koko.file"
        }
    ]

    readonly property list<QtObject> otherHiddenUiActions: [
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            separator: true
        },
        Kirigami.Action {
            id: selectAllAction
            AC.ActionCollection.action: AC.StandardActionData.SelectAll
            AC.ActionCollection.collection: "org.kde.koko.gallery"
            enabled: page.visible && !page.isEmpty && !page.showingCollections && !page.disallowMassSelection
            displayHint: Kirigami.DisplayHint.AlwaysHide
            onTriggered: selectionModel.select(gridView.model.index(0, 0), ItemSelectionModel.Select | ItemSelectionModel.Columns)
        },
        Kirigami.Action {
            id: deselectAllAction
            AC.ActionCollection.action: AC.StandardActionData.Deselect
            AC.ActionCollection.collection: "org.kde.koko.gallery"
            enabled: page.visible && !page.isEmpty && !page.showingCollections && !page.disallowMassSelection
            displayHint: Kirigami.DisplayHint.AlwaysHide
            onTriggered: selectionModel.clearSelection()
        },
        Kirigami.Action {
            id: invertSelectionAction
            AC.ActionCollection.action: "InvertSelection"
            AC.ActionCollection.collection: "org.kde.koko.gallery"
            enabled: page.visible && !page.isEmpty && !page.showingCollections && !page.disallowMassSelection
            displayHint: Kirigami.DisplayHint.AlwaysHide
            onTriggered: selectionModel.select(gridView.model.index(0, 0), ItemSelectionModel.Toggle | ItemSelectionModel.Columns)
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            separator: true
        },
        Kirigami.Action {
            id: toggleFileNamesAction
            AC.ActionCollection.action: "ToggleFileNames"
            AC.ActionCollection.collection: "org.kde.koko.gallery"
            checked: page.showFileNames
            enabled: page.visible && !page.showingCollections
            displayHint: Kirigami.DisplayHint.AlwaysHide
            onTriggered: {
                if (Kirigami.Settings.isMobile) {
                    Koko.Config.showFileNamesMobile = !page.showFileNames
                } else {
                    Koko.Config.showFileNames = !page.showFileNames
                }
                Koko.Config.save();
            }
        }
    ]

    readonly property list<QtObject> settings: [
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            separator: true
            visible: Kirigami.Settings.isMobile && !mainWindow.wideScreen
        },
        Kirigami.Action {
            AC.ActionCollection.action: "Preferences"
            AC.ActionCollection.collection: "org.kde.globalactions"
            visible: Kirigami.Settings.isMobile && !mainWindow.wideScreen
            displayHint: Kirigami.DisplayHint.AlwaysHide
            onTriggered: page.mainWindow.pageStack.pushDialogLayer(page.mainWindow.configurationView)
        }
    ]

    Component {
        id: kirigamiActionComponent
        Kirigami.Action {}
    }

    actions: [...toolBarActions, ...extraHiddenUiActions, ...fileMenuActions, ...otherHiddenUiActions, ...settings]

    title: page.galleryModel.title

    Binding {
        target: page
        property: "titleDelegate"
        value: navigatorTitleComponent
        when: !Kirigami.Settings.isMobile && page.canNavigate
        restoreMode: Binding.RestoreBindingOrValue
        // So we can continue to use the default title delegate when wanted
    }

    header: Loader {
        height: active ? implicitHeight : 0
        // On mobile, sharing the navigation with actions takes too much width
        active: Kirigami.Settings.isMobile && page.canNavigate
        sourceComponent: mobileHeader
    }

    Component {
        id: mobileHeader

        Rectangle {
            Kirigami.Theme.colorSet: Kirigami.Theme.View
            Kirigami.Theme.inherit: false
            color: Kirigami.Theme.backgroundColor

            implicitHeight: mobileHeaderLayout.implicitHeight

            ColumnLayout {
                id: mobileHeaderLayout
                anchors.left: parent.left
                anchors.right: parent.right

                spacing: 0

                Loader {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.margins: Kirigami.Units.smallSpacing

                    sourceComponent: navigatorTitleComponent
                }

                Kirigami.Separator {
                    Layout.fillWidth: true
                }
            }
        }
    }

    Component {
        id: navigatorTitleComponent

        NavigatorComponent {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.maximumWidth: implicitWidth
            galleryModel: page.galleryModel
            canNavigateBackward: page.canNavigateBackward
            canNavigateForward: page.canNavigateForward
            flat: Kirigami.Settings.isMobile

            onNavigate: (path) => { page.navigate(path); }
            onNavigateBackward: page.navigateBackward()
            onNavigateForward: page.navigateForward()
        }
    }

    background: Rectangle {
        Kirigami.Theme.colorSet: Kirigami.Theme.View
        color: Kirigami.Theme.backgroundColor
    }

    Keys.onPressed: (event) => {
        switch (event.key) {
            case Qt.Key_Escape:
                selectionModel.clearSelection()
                break;
            default:
                break;
        }
    }

    Koko.GallerySortFilterProxyModel {
        id: gallerySortFilterProxyModel

        sourceModel: page.galleryModel
        sortBehavior: Koko.Config.sortBehavior
        sortMode: Koko.GallerySortFilterProxyModel.Name
        sortReversed: false
        filterString: ""
    }

    ItemSelectionModel {
        id: selectionModel
        model: gallerySortFilterProxyModel
    }

    Connections {
        target: gallerySortFilterProxyModel
        function onModelReset() {
            // HACK: ItemSelectionModel does not emit hasSelectionChanged
            //       after model reset results in no selection
            page.selectionMode = Qt.binding(() => selectionModel.hasSelection);
        }
    }

    Koko.CutFileHelper {
        id: cutFileHelper
    }

    bottomPadding: inlineStatusBar.effectiveHeight

    FontMetrics {
        id: delegateFontMetrics
        font: Kirigami.Theme.defaultFont
    }

    GridView {
        id: gridView        

        leftMargin: Kirigami.Units.smallSpacing
        topMargin: Kirigami.Units.smallSpacing

        cellWidth: Math.floor(Math.max(1, width - leftMargin) / Math.floor(Math.max(1, width - leftMargin) / (Koko.Config.iconSize + Kirigami.Units.largeSpacing * 2)))
        cellHeight: page.showFileNames ? Koko.Config.iconSize + Kirigami.Units.gridUnit * 4 : Koko.Config.iconSize + Kirigami.Units.gridUnit * 2
        highlightMoveDuration: 0
        keyNavigationEnabled: true
        reuseItems: true

        onVisibleChanged: {
            if (gridView.visible) {
                // Ensure the last image in the dismissed media view is the current index
                if (page.pendingMediaViewIndex !== -1) {
                    const index = page.pendingMediaViewIndex;
                    page.pendingMediaViewIndex = -1;

                    // NOTE: We have to defer this until the gridView is visible and then
                    // some, otherwise the view doesn't snap to the currentItem correctly
                    Qt.callLater(() => {
                        gridView.currentIndex = index;
                    });
                }

                // Ensure we have activeFocus
                Qt.callLater(() => gridView.forceActiveFocus());
            }
        }

        model: gallerySortFilterProxyModel

        // Prioritize thumbnailing delegates closest to the currentIndex
        function calculateThumbnailPriority(delegate: Item): int {
            const distance = Math.abs(delegate.index - gridView.currentIndex);
            const isAfter = delegate.index > gridView.currentIndex;
            const coveredPenalty = page.mainWindow.pageStack.layers.depth > 1 ? 1000000 : 0;
            return coveredPenalty + (distance * 2) - (isAfter ? 1 : 0);
        }

        Drag.dragType: Drag.Automatic
        DragHandler {
            id: dragHandler
            property GalleryDelegate dragItem: null
            readonly property bool draggingMultipleSelection: dragItem && dragItem.selected && selectionModel.selectedIndexes.length > 1
            readonly property bool hasDragImage: dragItem && gridView.Drag.active
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
            enabled: page.isFolderView
            target: null
            onActiveChanged: {
                if (!active) {
                    dragItem = null;
                    gridView.Drag.active = false;
                    gridView.Drag.imageSource = "";
                    gridView.Drag.mimeData = ({});
                    return;
                }
                const contentPressPos = gridView.mapToItem(gridView.contentItem, centroid.pressPosition);
                dragItem = gridView.itemAt(contentPressPos.x, contentPressPos.y);
                // Only a valid drag with something at the cursor position
                if (!dragItem) {
                    return;
                }
                if (draggingMultipleSelection) {
                    // QQuickDragAttachedPrivate::createMimeData() can't encode
                    // QMetaType(QList<QUrl>) to text/uri-list automatically.
                    const stringList = selectionModel.selectedIndexes.map(index => selectionModel.model.data(index, AbstractGalleryModel.UrlRole).toString());
                    gridView.Drag.mimeData = {"text/uri-list" : stringList};
                    gridView.Drag.hotSpot = centroid.position
                    // Only shows the currently visible items centered on the dragged item.
                    // We don't grab an image containing absolutely all selected items because it could be massive.
                    gridView.grabToImage(result => {
                        gridView.Drag.imageSource = result.url;
                        gridView.Drag.active = true;
                    });
                    return;
                }
                gridView.Drag.mimeData = {"text/uri-list" : [dragItem.url]};
                gridView.Drag.hotSpot = gridView.mapToItem(dragItem, centroid.position);
                dragItem.grabToImage(result => {
                    gridView.Drag.imageSource = result.url;
                    gridView.Drag.active = true;
                });
            }
        }

        Koko.FileDropArea {
            id: gridViewDropArea
            anchors.fill: parent

            z: -1 // Allow delegate drop area to take precedence

            window: Window.window
            rootUrl: enabled ? page.galleryModel.path : ""
            enabled: page.isFolderView

            onDroppedUrls: (urls) => page.highlightUrls(urls)
        }

        Rectangle {
            anchors.fill: parent
            color: Kirigami.Theme.hoverColor

            opacity: gridViewDropArea.containsDrag ? 0.2 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: Kirigami.Units.shortDuration
                    easing.type: Easing.InOutQuad
                }
            }
        }

        delegate: GalleryDelegate {
            id: delegate

            fontMetrics: delegateFontMetrics
            fileNamesEnabled: page.showFileNames

            GridView.onPooled: { thumbnailPriority = -1; }
            GridView.onReused: { thumbnailPriority = Qt.binding(() => gridView.calculateThumbnailPriority(delegate)); }
            thumbnailPriority: gridView.calculateThumbnailPriority(delegate)

            highlighted: selected
            selected: selectionModel.selectedIndexes.includes(gridView.model.index(index, 0)) || (delegateDropAreaLoader.item?.containsDrag ?? false)
            isCut: cutFileHelper.urls.some(cutUrl => cutUrl.toString() === url.toString())
            selectionMode: page.selectionMode

            TapHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                acceptedButtons: Qt.RightButton | Qt.LeftButton
                onTapped: (eventPoint, button) => {
                    if (button === Qt.RightButton) {
                        delegate.showMenu();
                    } else if (button === Qt.LeftButton) {
                        if (point.modifiers & Qt.ShiftModifier) {
                            delegate.shiftSelect();
                        } else if (point.modifiers & Qt.ControlModifier) {
                            delegate.ctrlSelect();
                        } else {
                            page.selectionMode ? delegate.ctrlSelect()
                                               : delegate.open();
                        }
                    }
                }
            }

            TapHandler {
                acceptedDevices: PointerDevice.TouchScreen
                onTapped: page.selectionMode ? delegate.ctrlSelect()
                                             : delegate.open()
                onLongPressed: page.selectionMode ? delegate.select()
                                                  : delegate.showMenu()
            }

            Loader {
                id: delegateDropAreaLoader
                anchors.fill: delegate

                active: page.isFolderView && delegate.itemType === Koko.AbstractGalleryModel.Folder

                sourceComponent: Koko.FileDropArea {
                    anchors.fill: parent
                    window: Window.window
                    rootUrl: delegate.url
                }
            }

            // Keep unselected items out of drag image with multiple selection.
            visible: dragHandler.draggingMultipleSelection && !dragHandler.hasDragImage && !selected ? 0 : 1

            Keys.onSpacePressed: delegate.ctrlSelect()
            Keys.onReturnPressed: event => Keys.enterPressed(event)
            Keys.onEnterPressed: page.selectionMode ? delegate.ctrlSelect()
                                                    : delegate.open()

            function open() {
                gridView.currentIndex = delegate.index;
                switch (delegate.itemType) {
                    case Koko.AbstractGalleryModel.Media:
                        page.openMediaViewPage(delegate.url);
                        break;
                    case Koko.AbstractGalleryModel.Folder:
                    case Koko.AbstractGalleryModel.Collection:
                        let gallerySortFilterProxyModelIndex = gallerySortFilterProxyModel.index(delegate.index, 0);
                        let galleryModelIndex = gallerySortFilterProxyModel.mapToSource(gallerySortFilterProxyModelIndex);
                        let path = page.galleryModel.pathForIndex(galleryModelIndex);

                        page.navigate(path);
                        break;
                    default:
                        break;
                }
            }

            function select() {
                if (page.showingCollections) {
                    return;
                }

                gridView.currentIndex = delegate.index;
                selectionModel.select(gridView.model.index(index, 0), ItemSelectionModel.ClearAndSelect);
            }

            function shiftSelect() {
                if (page.showingCollections) {
                    return;
                }

                let fromIndex = Math.min(gridView.currentIndex, delegate.index);
                let toIndex = Math.max(gridView.currentIndex, delegate.index);

                // NOTE: This is not performant, but QML API doesn't allow for anything better
                for (let i = fromIndex; i <= toIndex; ++i) {
                    selectionModel.select(gridView.model.index(i, 0), ItemSelectionModel.Select);
                }
            }

            function ctrlSelect() {
                if (page.showingCollections) {
                    return;
                }

                gridView.currentIndex = delegate.index;
                selectionModel.select(gridView.model.index(index, 0), ItemSelectionModel.Toggle);
            }

            function showMenu() {
                if (page.showingCollections) {
                    return;
                }

                gridView.currentIndex = delegate.index;
                if (!selectionModel.selectedIndexes.includes(gridView.model.index(index, 0))) {
                    selectionModel.select(gridView.model.index(index, 0), ItemSelectionModel.ClearAndSelect);
                }

                let list = [];

                list.push(favoriteAction);
                list.push(shareAction);

                let separatorAction = kirigamiActionComponent.createObject(this, {
                    separator: true
                });
                list.push(separatorAction);

                list.push(restoreTrashAction);

                for (let fileMenuAction of fileMenuActions) {
                    list.push(fileMenuAction);
                }

                let contextMenu = galleryContextMenu.createObject(page.mainWindow, {
                    galleryActions: list,
                    titleText: selectionModel.selectedIndexes.length === 1 ? selectionModel.model.data(selectionModel.selectedIndexes[0], AbstractGalleryModel.NameRole)
                                                                           : i18np("%1 item", "%1 items", selectionModel.selectedIndexes.length)
                }) as GalleryContextMenu;

                contextMenu.popup();
                contextMenu.closed.connect(() => { contextMenu.destroy() });
            }

            Controls.AbstractButton {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.margins: Kirigami.Units.smallSpacing

                width: Kirigami.Units.iconSizes.smallMedium
                height: Kirigami.Units.iconSizes.smallMedium
                z: gridView.z + 2

                visible: (delegate.itemType === Koko.AbstractGalleryModel.Media
                         || delegate.itemType === Koko.AbstractGalleryModel.Folder)
                        // keep button hidden when generating the drag image
                        && !dragHandler.draggingMultipleSelection && !dragHandler.active

                focusPolicy: Qt.NoFocus

                onClicked: delegate.ctrlSelect()

                contentItem: Kirigami.Icon {
                    source: delegate.selected ? "emblem-remove" : "emblem-added"
                    active: parent.hovered
                }

                opacity: (delegate.hovered || page.selectionMode) ? 0.5 : 0
            }
        }

        Kirigami.PlaceholderMessage {
            anchors.centerIn: parent
            // TODO: Distinguish between search ("No media matching your search") and
            // no items in the location, currently difficult due to filtering after
            text: i18n("No media found")
            visible: page.isEmpty
            width: parent.width - (Kirigami.Units.gridUnit * 2)
        }

        GalleryInlineStatusBar {
            id: inlineStatusBar

            visible: !(dragHandler.draggingMultipleSelection && !dragHandler.hasDragImage)

            text: {
                // NOTE: Whilst scrolling, the HoverHandler on GridView seems to
                // set hovered false sporadically. No workaround seems possible.
                if (inlineStatusBar.parentHovered) {
                    const p = inlineStatusBar.parentPoint.position;
                    const index = gridView.indexAt(Math.round(p.x), Math.round(p.y));
                    if (index !== -1) {
                        return gridView.model.index(index, 0).data(AbstractGalleryModel.NameRole);
                    }
                }

                if (selectionModel.selectedIndexes.length === 1) {
                    return selectionModel.selectedIndexes[0].data(AbstractGalleryModel.NameRole);
                }

                if (selectionModel.selectedIndexes.length > 1) {
                    return i18ncp("@info:status", "%1 item selected", "%1 items selected",
                                  selectionModel.selectedIndexes.length);
                }

                if (gridView.count !== 0) {
                    return i18ncp("@info:status", "%1 item", "%1 items", gridView.count);
                }

                return "";
            }
        }

        function setThumbnailSize(size) {
            const minSize = 80;
            const maxSize = 256;
            const stepSize = 16;

            size = Math.round(size / stepSize) * stepSize; // snap
            size = Math.max(minSize, Math.min(maxSize, size)); // clamp

            if (size !== Koko.Config.iconSize) {
                Koko.Config.iconSize = size;
                Koko.Config.save();
            }
        }

        function adjustThumbnailSize(steps) {
            setThumbnailSize(Koko.Config.iconSize + steps * 16);
        }

        Shortcut {
            sequences: [StandardKey.ZoomIn]
            context: Qt.WindowShortcut
            enabled: gridView.visible
            onActivated: gridView.adjustThumbnailSize(1)
        }

        Shortcut {
            sequences: [StandardKey.ZoomOut]
            context: Qt.WindowShortcut
            enabled: gridView.visible
            onActivated: gridView.adjustThumbnailSize(-1)
        }

        WheelHandler {
            id: wheelHandler
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            acceptedModifiers: Qt.ControlModifier

            onWheel: (event) => {
                const steps = Math.trunc(wheelHandler.rotation / 15); // 15 degrees is 120 angleDelta is 1 step
                if (steps !== 0) {
                    wheelHandler.rotation -= steps * 15;
                    gridView.adjustThumbnailSize(steps);
                }
            }
        }

        PinchHandler {
            id: pinchHandler

            target: null
            grabPermissions: PointerHandler.CanTakeOverFromAnything

            property int startSize: 0

            onActiveChanged: {
                if (active) {
                    pinchHandler.startSize = Koko.Config.iconSize;
                }
            }

            onScaleChanged: gridView.setThumbnailSize(startSize * scale)
        }

        MouseArea {
            anchors.fill: parent

            cursorShape: undefined
            acceptedButtons: Qt.BackButton | Qt.ForwardButton
            onPressed: (mouse) => {
                if (mouse.button === Qt.BackButton) {
                    mouse.accepted = true;
                    page.navigateBackward();
                } else if (mouse.button === Qt.ForwardButton) {
                    mouse.accepted = true;
                    page.navigateForward();
                }
            }
        }
    }

    Component {
        id: galleryContextMenu
        GalleryContextMenu {}
    }
}
