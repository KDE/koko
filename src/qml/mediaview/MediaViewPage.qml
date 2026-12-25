/*
 * SPDX-FileCopyrightText: 2015 Vishesh Handa <vhanda@kde.org>
 * SPDX-FileCopyrightText: 2017 Atul Sharma <atulsharma406@gmail.com>
 * SPDX-FileCopyrightText: 2017 Marco Martin <mart@kde.org>
 * SPDX-FileCopyrightText: 2021 Carl Schwan <carlschwan@kde.org>
 * SPDX-FileCopyrightText: 2025 Anders Lund <anders@alweb.dk>
 * SPDX-FileCopyrightText: 2025 Oliver Beard <olib141@outlook.com>
 *
 * SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
 */

pragma ComponentBehavior: Bound

import QtQuick
import QtQml
import QtQuick.Window
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kirigami.actioncollection as AC
import org.kde.kirigamiaddons.components as KAC
import org.kde.koko as Koko
import org.kde.photos.thumbnails as KokoThumbnails

Kirigami.Page {
    id: root

    required property Koko.NavigationActions navigationActions
    required property Kirigami.ApplicationWindow mainWindow
    required property Koko.GallerySortFilterProxyModel gallerySortFilterProxyModel
    required property url url

    property int lastWindowVisibility: mainWindow.visibility
    property bool lastControlsVisibility: true

    property bool zoomToFill: false

    // A model that is still populating might not yet contain the index we want to show
    property bool modelReady: false

    // Signal the index of the image (in the gallerySortFilterProxyModel) we're looking at
    signal currentIndexChanged(index: int)

    function updateModelReady() {
        if (modelReady) {
            return;
        }

        if (root.gallerySortFilterProxyModel.sourceModel.status === Koko.AbstractGalleryModel.Loaded) {
            // Find index of the image we're showing in the model
            for (let i = 0; i < mediaViewFilterModel.rowCount(); ++i) {
                let index = mediaViewFilterModel.index(i, 0);
                if (mediaViewFilterModel.data(index, Koko.AbstractGalleryModel.UrlRole) === root.url) {
                    listView.currentIndex = i;
                    thumbnailView.positionViewAtIndex(index, ListView.Center);
                    root.modelReady = true;
                }
            }
        }
    }

    Connections {
        target: root.gallerySortFilterProxyModel.sourceModel

        function onStatusChanged() {
            updateModelReady();
        }
    }

    Connections {
        target: fileMenuManager

        function onFilesTrashed(urls) {
            mainWindow.showPassiveNotification(
                i18ncp("@info","%1 item moved to trash", "%1 items moved to trash", urls.length),
                "long",
                i18nc("Undo moving items to trash", "Undo"),
                function() {
                    fileMenuManager.undoTrash(urls);
                }
            )
        }
    }

    // exit full screen on mobile, where only image view should be full screen.
    onBackRequested: {
        if (Kirigami.Settings.isMobile && applicationWindow().visibility === Window.FullScreen) {
            applicationWindow().visibility = Window.Windowed
        }
    }

    Koko.MediaViewFilterModel {
        id: mediaViewFilterModel

        sourceModel: root.gallerySortFilterProxyModel
    }

    Component.onCompleted: {
        root.mainWindow.controlsVisible = true;
        listView.forceActiveFocus();

        updateModelReady();
    }

    title: Koko.DirModelUtils.fileNameOfUrl(root.url)
    titleDelegate: Kirigami.TitleSubtitle {
        title: root.title
        subtitle: root.modelReady ? i18nc("@info", "%1 of %2", listView.currentIndex + 1, listView.count) : ""
    }

    leftPadding: 0
    rightPadding: 0
    topPadding: 0
    bottomPadding: 0

    Koko.FileInfo {
        id: currentFileInfo
        source: root.url

        onUploaded: url => KokoThumbnails.ThumbnailManager.dropThumbnail(url)
        onUploadFailed: (url, backupPath) => {
            const message = backupPath
                ? xi18nc("@info", "Could not save changes to <filename>%1</filename>. The edited image was kept at <filename>%2</filename>.", Koko.DirModelUtils.fileNameOfUrl(url), backupPath)
                : xi18nc("@info", "Could not save changes to <filename>%1</filename>.", Koko.DirModelUtils.fileNameOfUrl(url));
            mainWindow.showPassiveNotification(message, "long", i18nc("@action:button", "Retry"), () => currentFileInfo.upload(url));
        }
    }

    onUrlChanged: exiv2Extractor.updateFavorite(root.url.toString().replace("file://", ""))
    Koko.Exiv2Extractor {
        id: exiv2Extractor
        filePath: currentFileInfo.localSource
    }

    readonly property list<QtObject> toolBarActions: [
        Kirigami.Action {
            id: favoriteAction
            AC.ActionCollection.action: "Favorite"
            AC.ActionCollection.collection: "org.kde.koko.file"

            icon.name: exiv2Extractor.favorite ? "starred-symbolic" : "non-starred-symbolic"
            tooltip: exiv2Extractor.favorite ? i18nc("@info:tooltip", "Remove from favorites") : i18nc("@info:tooltip", "Add to favorites")

            checked: exiv2Extractor.favorite
            onToggled: {
                exiv2Extractor.toggleFavorite(listView.currentItem.url.toString().replace("file://", ""));
                // makes change immediate
                kokoProcessor.removeFile(listView.currentItem.url.toString().replace("file://", ""));
                kokoProcessor.addFile(listView.currentItem.url.toString().replace("file://", ""));
            }
        },
        Kirigami.Action {
            id: editAction
            AC.ActionCollection.action: "EditImage"
            AC.ActionCollection.collection: "org.kde.koko.mediaview"

            visible: currentFileInfo.writable && ((listView.currentItem && listView.currentItem.type === Koko.FileInfo.RasterImageType) || (imagePlaceholder && imagePlaceholder.type === Koko.FileInfo.RasterImageType))
            enabled: visible && listView.currentItem?.url === root.url && listView.currentItem.canEdit
                && mainWindow.pageStack.layers.depth < 3
            onTriggered: {
                if (!editAction.enabled) {
                    return;
                }
                const sourceUrl = root.url;
                const localUrl = currentFileInfo.localSource;
                const page = root.mainWindow.pageStack.layers.push(Qt.createComponent("org.kde.photos.editor", "EditorView"), {
                    mainWindow: root.mainWindow,
                    imageUrl: localUrl,
                    mimeType: listView.currentItem.mimeType,
                    // Without this, there's an odd glitch where the page will show for a brief moment
                    // before the show animation runs.
                    visible: false
                })
                page.imageEdited.connect(function() {
                    KokoThumbnails.ThumbnailManager.dropThumbnail(page.imageUrl);
                    if (page.imageUrl.toString() === localUrl.toString()) {
                        currentFileInfo.upload(sourceUrl);
                    }
                });
            }
        },
        ShareAction {
            id: shareAction
            AC.ActionCollection.action: "Share"
            AC.ActionCollection.collection: "org.kde.koko.mediaview"
            application: root.mainWindow
            tooltip: {
                if (!listView.currentItem) {
                    return "";
                }
                if (listView.currentItem.type === Koko.FileInfo.VideoType) {
                    return i18nc("@info:tooltip", "Share this video");
                }
                return i18nc("@info:tooltip", "Share this image");
            }

            inputData: {
                return {
                    urls: [root.url.toString()],
                    mimeType: [listView.currentItem?.mimeType ?? imagePlaceholder?.mimeType]
                }
            }
        },
        Kirigami.Action {
            id: infoAction
            AC.ActionCollection.action: "Info"
            AC.ActionCollection.collection: "org.kde.koko.mediaview"

            displayHint: Kirigami.DisplayHint.KeepVisible

            tooltip: {
                if (!listView.currentItem) {
                    return "";
                }
                if (listView.currentItem.type === Koko.FileInfo.VideoType) {
                    return i18nc("@info:tooltip", "See information about this video");
                }
                return i18nc("@info:tooltip", "See information about this image");
            }

            enabled: Kirigami.Settings.isMobile ? true : root.mainWindow.controlsVisible
            checked: false
            onToggled: {
                if (checked) {
                // TODO: Should probably do this in infoSidebarLoader
                infoSidebarLoader.forceActiveFocus();
            }}
        },
        Kirigami.Action {
            id: contextDrawerAction
            visible: Kirigami.Settings.isMobile
            AC.ActionCollection.action: "ContextDrawer"
            AC.ActionCollection.collection: "org.kde.koko.mediaview"
            icon.name: "view-more-symbolic"
            tooltip: i18nc("@info:tooltip", "Actions");
            onTriggered: root.createContextMenu()
        }
    ]

    Component {
        id: kirigamiActionComponent
        Kirigami.Action {}
    }

    Koko.FileMenuManager {
        id: fileMenuManager
        urls: listView.currentItem ? [listView.currentItem.url] : []
        enabled: root.visible && root.enabled
        window: root.Window.window
    }

    readonly property list<Kirigami.Action> fileMenuActions: [
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canSaveAs
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.SaveAs
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canOpenFolder
            visible: enabled
            AC.ActionCollection.action: "OpenFolder"
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canOpenWith
            visible: enabled
            AC.ActionCollection.action: "OpenWith"
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canCut
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.Cut
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canCopy
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.Copy
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canCopyPath
            visible: enabled
            AC.ActionCollection.action: "CopyPath"
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canRenameFile
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.RenameFile
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canMoveToTrash
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.MoveToTrash
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canDeleteFile
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.DeleteFile
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canPrint
            visible: enabled
            AC.ActionCollection.action: AC.StandardActionData.Print
            AC.ActionCollection.collection: "org.kde.koko.file"
        },
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            enabled: fileMenuManager.enabled && fileMenuManager.canProperties
            visible: enabled
            AC.ActionCollection.action: "Properties"
            AC.ActionCollection.collection: "org.kde.koko.file"
        }
    ]

    readonly property list<Kirigami.Action> imageNavigationActions: [
        Kirigami.Action {
            id: previousImageAction
            AC.ActionCollection.action: "PreviousImage"
            AC.ActionCollection.collection: "org.kde.koko.mediaview"

            // Hidden from toolbars (floating arrow buttons already cover this),
            // but kept in page actions so shortcuts and the context menu work.
            displayHint: Kirigami.DisplayHint.AlwaysHide
            icon.name: Application.layoutDirection === Qt.RightToLeft ? "arrow-right-symbolic" : "arrow-left-symbolic"
            visible: listView.count > 1
            enabled: root.modelReady && listView.currentIndex > 0
            onTriggered: listView.decrementCurrentIndex()
        },
        Kirigami.Action {
            id: nextImageAction
            AC.ActionCollection.action: "NextImage"
            AC.ActionCollection.collection: "org.kde.koko.mediaview"

            // Hidden from toolbars (floating arrow buttons already cover this),
            // but kept in page actions so shortcuts and the context menu work.
            displayHint: Kirigami.DisplayHint.AlwaysHide
            icon.name: Application.layoutDirection === Qt.RightToLeft ? "arrow-left-symbolic" : "arrow-right-symbolic"
            visible: listView.count > 1
            enabled: root.modelReady && listView.currentIndex < listView.count - 1
            onTriggered: listView.incrementCurrentIndex()
        }
    ]

    readonly property list<Kirigami.Action> otherHiddenUiActions: [
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            separator: true
            visible: slideshowAction.visible
        },
        Kirigami.Action {
            id: slideshowAction
            AC.ActionCollection.action: "Slideshow"
            AC.ActionCollection.collection: "org.kde.koko.mediaview"

            displayHint: Kirigami.DisplayHint.AlwaysHide

            // TODO: Checkable would be best, then toggle slideshow with changed i18n hint in text and dynamic tooltip text

            visible: listView.count > 1 && !slideshowManager.running
            onTriggered: Kirigami.Settings.isMobile ? mobileSlideshowConfig.open() : slideshowManager.start()
        },
        Kirigami.Action {
            id: showControlsAction
            AC.ActionCollection.action: "ShowControls"
            AC.ActionCollection.collection: "org.kde.koko.mediaview"

            displayHint: Kirigami.DisplayHint.AlwaysHide

            tooltip: root.mainWindow.controlsVisible ? i18nc("@info:tooltip", "Enter immersive viewing mode")
                                                     : i18nc("@info:tooltip", "Exit immersive viewing mode")

            visible: !Kirigami.Settings.isMobile
            checked: root.mainWindow.controlsVisible
            onToggled: root.mainWindow.controlsVisible = !root.mainWindow.controlsVisible
        },
        Kirigami.Action {
            id: showThumbnailToolBarAction
            AC.ActionCollection.action: "ShowThumbnailToolBar"
            AC.ActionCollection.collection: "org.kde.koko.mediaview"

            displayHint: Kirigami.DisplayHint.AlwaysHide


            visible: !Kirigami.Settings.isMobile
            enabled: root.mainWindow.controlsVisible
            checked: Koko.Config.imageViewPreview
            onToggled: {
                Koko.Config.imageViewPreview = !Koko.Config.imageViewPreview;
                Koko.Config.save();
            }
        },
        Kirigami.Action {
            id: fullscreenAction
            AC.ActionCollection.action: AC.StandardActionData.FullScreen
            AC.ActionCollection.collection: "org.kde.koko.mediaview"

            displayHint: Kirigami.DisplayHint.AlwaysHide

            visible: !slideshowManager.running
            checked: root.mainWindow.visibility === Window.FullScreen
            onToggled: {
                if (checked) {
                    // Enter full screen
                    root.lastControlsVisibility = root.mainWindow.controlsVisible
                    root.lastWindowVisibility = root.mainWindow.visibility
                    root.mainWindow.visibility = Window.FullScreen;
                    root.mainWindow.controlsVisible = false;
                } else {
                    // Exit full screen
                    // Work around https://qt-project.atlassian.net/browse/QTBUG-145832
                    root.mainWindow.visibility = Window.Windowed;
                    root.mainWindow.visibility = root.lastWindowVisibility;
                    if (!root.mainWindow.controlsVisible) {
                        root.mainWindow.controlsVisible = root.lastControlsVisibility;
                    }
                }
                listView.forceActiveFocus();
            }
       }
    ]

    readonly property list<QtObject> settings: [
        Kirigami.Action {
            displayHint: Kirigami.DisplayHint.AlwaysHide
            separator: true
        },
        Kirigami.Action {
            AC.ActionCollection.action: "Preferences"
            AC.ActionCollection.collection: "org.kde.globalactions"
            displayHint: Kirigami.DisplayHint.AlwaysHide
            onTriggered: root.mainWindow.pageStack.pushDialogLayer(root.mainWindow.configurationView)
        }
    ]

    actions: [...toolBarActions, ...imageNavigationActions, ...fileMenuActions, ...otherHiddenUiActions, ...settings]

    SlideshowManager {
        id: slideshowManager

        // next slide
        onTriggered: {
            if (Koko.Config.randomizeImages) {
                listView.currentIndex = getNextSlide();
                return;
            }
            if (listView.currentIndex < listView.count - 1) {
                listView.incrementCurrentIndex();
            } else {
                if (Koko.Config.loopImages) {
                    listView.currentIndex = 0;
                } else {
                    slideshowTimer.stop();
                }
            }
        }
        // function that gets the next slide
        // ensures we don't land on the same image
        function getNextSlide(): int {
            if (listView.count < 2) { // stop if there's only 1 image
                slideshowTimer.stop();
                return 0;
            }
            const roll = Math.floor(Math.random() * Math.floor(listView.count));
            if (roll != listView.currentIndex) {
                return roll;
            } else {
                return getNextSlide();
            }
        }
    }

    QQC2.StackView.onDeactivating: {
        if (slideshowManager.running) {
            slideshowManager.stop()
        }
        if (root.mainWindow.visibility === Window.FullScreen
            && root.lastWindowVisibility !== Window.FullScreen) {
            root.mainWindow.visibility = root.lastWindowVisibility;
        }
    }

    function close(): void {
        if (root.mainWindow.footer) {
            root.mainWindow.footer.visible = true;
        }
        root.mainWindow.globalDrawer.enabled = true;
        root.mainWindow.pageStack.layers.pop();
    }

    background: Rectangle {
        color: {
            switch (Koko.Config.imageViewBackgroundColor) {
                case Koko.Config.Black:
                    return "black";
                case Koko.Config.White:
                    return "white";
                case Koko.Config.Theme:
                    return Kirigami.Theme.backgroundColor;
                case Koko.Config.Gray:
                    return "gray";
            }
        }
    }

    Keys.onPressed: (event) => {
        switch(event.key) {
            case Qt.Key_Escape:
                if (slideshowManager.running) {
                    slideshowManager.stop();
                } else if (root.mainWindow.visibility == Window.FullScreen) {
                    root.mainWindow.visibility = lastWindowVisibility;
                } else {
                    root.close();
                }
                break;
            default:
                break;
        }
    }

    DelegateLoader {
        id: imagePlaceholder
        anchors.fill: listView

        z: 1
        index: 0

        asynchronous: false
        url: root.url
        supportsVideo: false

        visible: !root.modelReady || !listView.currentItem || listView.currentItem.status !== Loader.Ready || !listView.currentItem.item.loaded
        onVisibleChanged: {
            if (!visible) {
                if (item && item.loaded) {
                    if (item.autoFit) {
                        listView.currentItem.item.resetToDefaultSize();
                    } else {
                        listView.currentItem.item.autoFit = false;
                        listView.currentItem.item.contentWidth = item.contentWidth;
                        listView.currentItem.item.contentHeight = item.contentHeight;
                        listView.currentItem.item.contentX = item.contentX;
                        listView.currentItem.item.contentY = item.contentY;
                    }
                }
                imagePlaceholder.destroy();
            }
        }

        Component.onCompleted: {
            if (root.modelReady) {
                imagePlaceholder.destroy();
            }
        }

        Rectangle {
            anchors.fill: parent
            z: -1
            color: {
                switch (Koko.Config.imageViewBackgroundColor) {
                    case Koko.Config.Black:
                        return "black";
                    case Koko.Config.White:
                        return "white";
                    case Koko.Config.Theme:
                        return Kirigami.Theme.backgroundColor;
                    case Koko.Config.Gray:
                        return "gray";
                }
            }
        }
    }

    function createContextMenu() {
        let list = [];

        let separatorAction = kirigamiActionComponent.createObject(this, {
            separator: true
        });

        list.push(favoriteAction);
        list.push(shareAction);
        list.push(fullscreenAction);

        list.push(separatorAction);

        list.push(editAction);

        list.push(separatorAction);

        for (let fileMenuAction of fileMenuActions) {
            list.push(fileMenuAction);
        }

        list.push(separatorAction);

        list.push(showControlsAction);
        list.push(showThumbnailToolBarAction);

        let contextMenu = mediaViewContextMenu.createObject(root.mainWindow, {
            mediaViewActions: list,
            titleText: root.title
        }) as MediaViewContextMenu;
        contextMenu.popup();
        contextMenu.closed.connect(() => { contextMenu.destroy() });
    }


    ListView {
        id: listView

        readonly property bool isCurrentItemDragging: currentItem !== null && currentItem.dragging
        readonly property bool isCurrentItemInteractive: currentItem !== null && currentItem.interactive

        anchors {
            top: parent.top
            left: parent.left
            right: infoSideBar.left
            bottom: Kirigami.Settings.isMobile ? mobileActionsToolBar.top : thumbnailToolBar.top
        }

        orientation: Qt.Horizontal
        snapMode: ListView.SnapOneItem
        highlightMoveDuration: 0
        interactive: !isCurrentItemInteractive
        highlightRangeMode: ListView.StrictlyEnforceRange
        pixelAligned: true
        reuseItems: true

        model: mediaViewFilterModel

        currentIndex: -1
        onCurrentIndexChanged: {
            if (currentIndex !== -1) {
                const gallerySortFilterProxyModelIndex = model.mapToSource(model.index(currentIndex, 0));
                root.currentIndexChanged(gallerySortFilterProxyModelIndex.row);
            }
        }

        property alias slideshow: slideshowManager

        onCountChanged: {
            if (count === 0 && modelReady) {
                infoAction.checked = false
                root.close();
            }
            if (currentIndex >= count) {
                currentIndex = count - 1
            }
        }

        onCurrentItemChanged: {
            if (currentItem && root.modelReady) {
                root.url = currentItem.url;
            }
            zoomBox.updateDisplayedZoom();
        }

        delegate: DelegateLoader {
            id: loader
            width: ListView.view.width
            height: ListView.view.height
            visible: {
                if (!root.modelReady) {
                    return false;
                }

                if (ListView.isCurrentItem) {
                    return true;
                }

                // Ensure we have previous and next images loaded, to avoid a blank frame when switching
                if (index === listView.currentIndex - 1 || index === listView.currentIndex + 1) {
                    return true;
                }

                return false;
            }

            Connections {
                target: loader.item
                function onContextMenuRequested() {
                    root.createContextMenu();
                }
            }
        }

        QQC2.RoundButton {
            id: previousButton

            readonly property bool shouldShow: !Kirigami.Settings.isMobile
                                            && root.mainWindow.controlsVisible
                                            && !listView.isCurrentItemDragging
                                            && !overviewControl.pressed
                                            && listView.currentIndex > 0

            anchors {
                left: parent.left
                leftMargin: Kirigami.Units.largeSpacing
                verticalCenter: parent.verticalCenter
            }

            visible: opacity > 0
            opacity: previousButton.shouldShow ? 1 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: Kirigami.Units.longDuration
                    easing.type: Easing.InOutQuad
                }
            }

            width: Kirigami.Units.gridUnit * 2
            height: width

            display: QQC2.AbstractButton.IconOnly
            action: previousImageAction
        }

        QQC2.RoundButton {
            id: nextButton

            readonly property bool shouldShow: !Kirigami.Settings.isMobile
                                            && root.mainWindow.controlsVisible
                                            && !listView.isCurrentItemDragging
                                            && !overviewControl.pressed
                                            && listView.currentIndex < listView.count - 1

            anchors {
                right: parent.right
                rightMargin: Kirigami.Units.largeSpacing
                verticalCenter: parent.verticalCenter
            }

            visible: opacity > 0
            opacity: nextButton.shouldShow ? 1 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: Kirigami.Units.longDuration
                    easing.type: Easing.InOutQuad
                }
            }

            width: Kirigami.Units.gridUnit * 2
            height: width

            display: QQC2.AbstractButton.IconOnly
            action: nextImageAction
        }

        KAC.FloatingToolBar {
            id: pageBar

            readonly property var raster: listView.currentItem?.rasterItem ?? null
            readonly property int pageCount: raster?.pageCount ?? 0
            readonly property var labels: {
                switch (listView.currentItem?.pageNavigationUnit) {
                case Koko.FileInfo.DocumentPage:
                    return {
                        previous: i18nc("@action:button", "Previous page"),
                        next: i18nc("@action:button", "Next page"),
                        status: (number) => i18nc("@info:status", "Page %1 of %2", number, pageBar.pageCount)
                    };
                case Koko.FileInfo.StaticImage:
                    return {
                        previous: i18nc("@action:button", "Previous image"),
                        next: i18nc("@action:button", "Next image"),
                        status: (number) => i18nc("@info:status", "Image %1 of %2", number, pageBar.pageCount)
                    };
                case Koko.FileInfo.ImageView:
                    return {
                        previous: i18nc("@action:button", "Previous view"),
                        next: i18nc("@action:button", "Next view"),
                        status: (number) => i18nc("@info:status", "View %1 of %2", number, pageBar.pageCount)
                    };
                default:
                    return { previous: "", next: "", status: () => "" };
                }
            }

            Kirigami.Theme.colorSet: Kirigami.Theme.Complementary
            parent: listView
            anchors {
                top: parent.top
                horizontalCenter: parent.horizontalCenter
                margins: Kirigami.Units.largeSpacing
            }
            z: 1
            visible: root.mainWindow.controlsVisible && listView.currentItem?.supportsPageNavigation === true
            padding: Kirigami.Units.smallSpacing
            leftPadding: padding + (Application.layoutDirection === Qt.LeftToRight ? Kirigami.Units.smallSpacing : 0)
            rightPadding: padding + (Application.layoutDirection === Qt.RightToLeft ? Kirigami.Units.smallSpacing : 0)

            contentItem: RowLayout {
                layoutDirection: Application.layoutDirection

                QQC2.Label {
                    id: pageStatus

                    horizontalAlignment: Text.AlignHCenter
                    text: pageBar.labels.status((pageBar.raster?.pageIndex ?? 0) + 1)
                    font.features: Object.assign({}, Kirigami.Theme.defaultFont.features, { "tnum": 1 })
                }

                QQC2.ToolButton {
                    id: previousPageButton

                    text: pageBar.labels.previous
                    icon.name: Application.layoutDirection === Qt.RightToLeft ? "go-previous-rtl-symbolic" : "go-previous-symbolic"
                    display: QQC2.AbstractButton.IconOnly
                    enabled: pageBar.raster?.loaded === true && pageBar.raster.pageIndex > 0
                    onClicked: pageBar.raster.stepPage(-1)
                    QQC2.ToolTip.text: text
                    QQC2.ToolTip.visible: hovered || visualFocus
                    QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                }

                QQC2.ToolButton {
                    id: nextPageButton

                    text: pageBar.labels.next
                    icon.name: Application.layoutDirection === Qt.RightToLeft ? "go-next-rtl-symbolic" : "go-next-symbolic"
                    display: QQC2.AbstractButton.IconOnly
                    enabled: pageBar.raster?.loaded === true && pageBar.raster.pageIndex < pageBar.raster.pageCount - 1
                    onClicked: pageBar.raster.stepPage(1)
                    QQC2.ToolTip.text: text
                    QQC2.ToolTip.visible: hovered || visualFocus
                    QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
            }
        }

        OverviewControl {
            id: overviewControl
            target: listView.currentItem ? listView.currentItem.item : null
            visible: !Kirigami.Settings.tabletMode && opacity > 0
            opacity: listView.currentItem !== null
                && listView.isCurrentItemInteractive
                && root.mainWindow.controlsVisible
                ? 1 : 0
            parent: listView
            // NOTE: The x and y values will often not be integers.
            // Not a problem unless you want to use them to position other elements.
            anchors {
                right: parent.right
                bottom: parent.bottom
                margins: Kirigami.Units.gridUnit
            }
            z: 1
            Behavior on opacity {
                OpacityAnimator {
                    duration: Kirigami.Units.longDuration
                    easing.type: !root.mainWindow.controlsVisible ? Easing.InOutQuad : Easing.InCubic
                }
            }
            Binding {
                target: overviewControl.target
                property: "contentX"
                value: overviewControl.target ?
                    -overviewControl.normalizedX * (overviewControl.target.contentWidth - overviewControl.target.width)
                    : 0
                when: overviewControl.pressed
                restoreMode: Binding.RestoreNone
            }
            Binding {
                target: overviewControl.target
                property: "contentY"
                value: overviewControl.target ?
                    -overviewControl.normalizedY * (overviewControl.target.contentHeight - overviewControl.target.height)
                    : 0
                when: overviewControl.pressed
                restoreMode: Binding.RestoreNone
            }
        }

        QQC2.BusyIndicator {
            id: busyIndicator
            property Loader target: listView.currentItem as Loader
            anchors.centerIn: parent
            parent: listView
            visible: running
            z: 1
            running: target && (target.status == Loader.Loading || target.item && target.item.loading)
            background: Rectangle {
                radius: height/2
                color: busyIndicator.palette.base
            }
            SequentialAnimation {
                running: busyIndicator.visible
                PropertyAction {
                    target: busyIndicator
                    property: "opacity"
                    value: 0
                }
                // Don't show if the waiting time is pretty short.
                // If we had some way to predict how long it might take,
                // it would be better to use that to decide whether or not
                // to show the BusyIndicator.
                PauseAnimation {
                    duration: 200
                }
                NumberAnimation {
                    target: busyIndicator
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: Kirigami.Units.veryLongDuration
                    easing.type: Easing.OutCubic
                }
            }
        }

        KAC.FloatingToolBar {
            id: zoomBar
            readonly property bool shouldShow: !Kirigami.Settings.isMobile && listView.currentItem !== null && root.mainWindow.controlsVisible && listView.currentItem.type != Koko.FileInfo.VideoType
            Kirigami.Theme.colorSet: Kirigami.Theme.Complementary
            parent: listView
            anchors {
                horizontalCenter: parent.horizontalCenter
                bottom: parent.bottom
                margins: Kirigami.Units.gridUnit
            }
            z: 1
            visible: opacity > 0
            opacity: shouldShow ? 1 : 0

            function zoomIn(): void {
                for (let i = 0; i < zoomBox.count; ++i) {
                    let z = zoomBox.valueAt(i)
                    if (z > Koko.State.zoom) {
                        zoomBar.applyManualZoom(z)
                        zoomBox.currentIndex = i
                        return
                    }
                }
            }

            function zoomOut(): void {
                for (let i = zoomBox.count - 1; i >= 0; --i) {
                    let z = zoomBox.valueAt(i)
                    if (z < Koko.State.zoom && z > 0) {
                        zoomBar.applyManualZoom(z)
                        zoomBox.currentIndex = i
                        return
                    }
                }
            }

            function applyManualZoom(value: real): void {
                const item = listView.currentItem?.item
                if (item) {
                    item.leaveAutoFit()
                }
                Koko.State.zoom = value
                zoomBox.updateDisplayedZoom()
            }

            function applyZoomMode(mode: string): void {
                root.zoomToFill = mode === "fill"
                listView.currentItem?.item?.resetToDefaultSize()
                zoomBox.updateDisplayedZoom()
            }

            Behavior on opacity {
                OpacityAnimator {
                    duration: Kirigami.Units.longDuration
                    easing.type: !root.mainWindow.controlsVisible ? Easing.InOutQuad : Easing.InCubic
                }
            }
            padding: Kirigami.Units.smallSpacing
            // TODO: remove this Binding when we depend on the Kirigami Addons version after 1.11.0
            Binding {
                target: zoomBar.background.Kirigami.Theme
                property: "inherit"
                value: true
            }
            contentItem: RowLayout {
                spacing: Kirigami.Units.smallSpacing
                QQC2.ComboBox {
                    id: zoomBox
                    // Strips other characters from a string to get a number
                    function parsePercent(string: string): real {
                        // Remove mnemonics and percent signs.
                        // We don't remove all non-number characters because attempting
                        // to do so could break locale specific number parsing.
                        let filtered = string.replace(RegExp(`${locale.percent}|[&%٪％]`, "gi"), "").trim()
                        // Number.fromLocaleString may throw an exception if the
                        // string isn't perfectly formatted for the locale.
                        try {
                            return Number.fromLocaleString(locale, filtered)
                        } catch (e1) {
                            try {
                                // Try US if non-US fails.
                                // Maybe the user forgot to use their locale?
                                // US number formatting has a lot in common with
                                // various South American, African and Asian locales.
                                if (locale.name !== "en_US") {
                                    return Number.fromLocaleString(Qt.locale("en_US"), filtered)
                                }
                                // Try parseFloat if already using US locale.
                                // Maybe the user wrote the number in a simpler way?

                                // Search for the locale's group separator and group separators that aren't sometimes decimal points.
                                // Escape periods so the group separator regex works correctly with periods.
                                const groupRegex = RegExp(`(${locale.groupSeparator.replace(/\./g, "\\.")}|[\s'’٬])+`, "g")
                                // Search for the locale's decimal point and common non-period decimal points.
                                const decimalRegex = RegExp(`(${locale.decimalPoint.replace(/\./g, "\\.")}|[,٫])+`)
                                // Remove group separators and replace decimal points with period to make it work better with parseFloat.
                                filtered = string.replace(groupRegex, "").replace(decimalRegex, ".")
                                return parseFloat(filtered)
                            } catch (e2) {
                                // Try parseFloat if US fails.
                                const groupRegex = RegExp(`(${locale.groupSeparator.replace(/\./g, "\\.")}|[\s'’٬])+`, "g")
                                const decimalRegex = RegExp(`(${locale.decimalPoint.replace(/\./g, "\\.")}|[,٫])+`)
                                filtered = string.replace(groupRegex, "").replace(decimalRegex, ".")
                                return parseFloat(filtered)
                            }
                        }
                    }
                    Kirigami.Theme.inherit: true
                    implicitContentWidthPolicy: QQC2.ComboBox.WidestText
                    readonly property var percentages: [
                        {text: i18nc("@item:inlistbox zoom percent", "25%"), zoom: 0.25},
                        {text: i18nc("@item:inlistbox zoom percent", "50%"), zoom: 0.5},
                        {text: i18nc("@item:inlistbox zoom percent", "75%"), zoom: 0.75},
                        {text: i18nc("@item:inlistbox zoom percent", "100%"), zoom: 1},
                        {text: i18nc("@item:inlistbox zoom percent", "150%"), zoom: 1.5},
                        {text: i18nc("@item:inlistbox zoom percent", "200%"), zoom: 2},
                        {text: i18nc("@item:inlistbox zoom percent", "300%"), zoom: 3},
                        {text: i18nc("@item:inlistbox zoom percent", "400%"), zoom: 4},
                        {text: i18nc("@item:inlistbox zoom percent", "600%"), zoom: 6},
                        {text: i18nc("@item:inlistbox zoom percent", "800%"), zoom: 8}
                    ]
                    model: zoomBox.percentages
                    textRole: "text"
                    valueRole: "zoom"
                    currentIndex: indexOfValue(Koko.State.zoom)
                    editable: true
                    // Prevent changing the text while the user is editing it using a timer.
                    Timer {
                        id: textEditedTimer
                        interval: 100
                        repeat: false
                        running: false
                        onTriggered: zoomBox.updateDisplayedZoom()
                    }
                    onActivated: (index) => {
                        if (index < 0) {
                            return
                        }
                        zoomBar.applyManualZoom(zoomBox.currentValue)
                    }
                    // The order in which text changed signals are emitted and
                    // currentIndex/currentText/currentValue changed signals are
                    // emitted makes it so we have to parse the text first to react
                    // in a timely manner to user input.
                    Connections {
                        target: zoomBox.contentItem
                        function onTextEdited() {
                            textEditedTimer.restart()
                            const text = zoomBox.contentItem.text
                            const index = zoomBox.find(text, Qt.MatchExactly)
                            const value = index >= 0 ? zoomBox.valueAt(index) : zoomBox.parsePercent(text) / 100
                            if (!Number.isFinite(value) || value <= 0) {
                                return
                            }
                            zoomBar.applyManualZoom(value)
                        }
                    }
                    function updateDisplayedZoom() {
                        const zoom = Koko.State.zoom
                        if (textEditedTimer.running || !zoom) {
                            return
                        }
                        const index = zoomBox.indexOfValue(zoom)
                        if (zoomBox.currentIndex === index && zoomBox.currentValue === zoom) {
                            return
                        }
                        const oldCursorPos = zoomBox.contentItem.cursorPosition
                        const oldTextLength = zoomBox.editText.length
                        zoomBox.currentIndex = index
                        zoomBox.editText = zoomBox.currentIndex > 0
                            ? zoomBox.currentText
                            : i18nc("@item:inlistbox zoom percent", "%1%", Math.round(zoom * 100))
                        const percentOffset = zoomBox.editText.endsWith(locale.percent)
                            ? locale.percent.length
                            : (zoomBox.editText.endsWith("%") ? 1 : 0)
                        // Preserve the cursor position relative to the end of the text before the percent sign
                        zoomBox.contentItem.cursorPosition = Math.min(oldCursorPos + (zoomBox.editText.length - oldTextLength),
                                                                      zoomBox.editText.length - percentOffset)
                    }
                    Connections {
                        target: Koko.State
                        function onZoomChanged() { zoomBox.updateDisplayedZoom() }
                    }
                }
                QQC2.ToolButton {
                    id: zoomOutButton
                    icon.name: "zoom-out"
                    text: i18nc("@action", "Zoom Out")
                    display: QQC2.AbstractButton.IconOnly
                    enabled: Koko.State.zoom > zoomBox.percentages[0].zoom
                    onClicked: zoomBar.zoomOut()
                }

                QQC2.ToolButton {
                    id: zoomInButton
                    icon.name: "zoom-in"
                    text: i18nc("@action", "Zoom In")
                    display: QQC2.AbstractButton.IconOnly
                    enabled: Koko.State.zoom < zoomBox.percentages[zoomBox.percentages.length - 1].zoom
                    onClicked: zoomBar.zoomIn()
                }

                QQC2.ToolSeparator {}

                QQC2.ToolButton {
                    id: zoomToFitButton
                    text: i18nc("@action:button Fit the whole image within the view", "Fit")
                    display: QQC2.AbstractButton.TextOnly
                    onClicked: zoomBar.applyZoomMode("fit")
                }

                QQC2.ToolButton {
                    id: zoomToFillButton
                    text: i18nc("@action:button Fill the view with the image, cropping it if necessary", "Fill")
                    display: QQC2.AbstractButton.TextOnly
                    onClicked: zoomBar.applyZoomMode("fill")
                }
            }
        }
    }

    // Desktop thumbnail toolbar
    QQC2.ToolBar {
        id: thumbnailToolBar

        readonly property bool shouldShow: !Kirigami.Settings.isMobile
                                        && root.mainWindow.controlsVisible
                                        && Koko.Config.imageViewPreview

        anchors {
            left: parent.left
            right: infoSideBar.left
            bottom: parent.bottom
            bottomMargin: thumbnailToolBar.shouldShow ? 0 : -height
        }

        Behavior on anchors.bottomMargin {
            NumberAnimation {
                duration: Kirigami.Units.longDuration
                easing.type: Easing.InOutQuad
            }
        }

        visible: anchors.bottomMargin > -height
        implicitHeight: thumbnailView.delegateSize + (padding * 2)

        Kirigami.Theme.colorSet: Kirigami.Theme.Complementary
        Kirigami.Theme.inherit: false

        padding: Kirigami.Units.largeSpacing
        position: QQC2.ToolBar.Footer

        contentItem: QQC2.ScrollView {
            id: thumbnailScrollView
            Layout.fillWidth: true
            Layout.fillHeight: true

            implicitWidth: -1 // Prevents binding loop, is unused due to anchors

            opacity: thumbnailToolBar.shouldShow ? 1 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: Kirigami.Units.longDuration
                    easing.type: Easing.InOutQuad
                }
            }

            QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff
            QQC2.ScrollBar.vertical.policy: QQC2.ScrollBar.AlwaysOff

            ThumbnailStrip {
                id: thumbnailView
                // Don't unload the model until we're off-screen
                model: (thumbnailToolBar.shouldShow || thumbnailToolBar.visible) ? listView.model : []
                currentIndex: listView.currentIndex
                onActivated: (index, url) => {
                    listView.currentIndex = index;
                }
                containerPadding: thumbnailToolBar.padding
            }
        }
    }

    // Mobile actions toolbar
    QQC2.ToolBar {
        id: mobileActionsToolBar

        readonly property bool shouldShow: Kirigami.Settings.isMobile && root.mainWindow.controlsVisible

        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            bottomMargin: mobileActionsToolBar.shouldShow ? 0 : -height
        }

        Behavior on anchors.bottomMargin {
            NumberAnimation {
                duration: Kirigami.Units.longDuration
                easing.type: Easing.InOutQuad
            }
        }

        visible: shouldShow && anchors.bottomMargin > -height

        Kirigami.Theme.colorSet: Kirigami.Theme.Complementary
        Kirigami.Theme.inherit: false

        position: QQC2.ToolBar.Footer

        contentItem: Kirigami.ActionToolBar {
            opacity: mobileActionsToolBar.shouldShow ? 1 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: Kirigami.Units.longDuration
                    easing.type: Easing.InOutQuad
                }
            }

            actions: root.toolBarActions
            alignment: Qt.AlignCenter
            display: QQC2.Button.TextUnderIcon
        }
    }

    // Information sidebar & drawer (mobile)
    Row {
        id: infoSideBar

        readonly property bool shouldShow: !Kirigami.Settings.isMobile && root.mainWindow.controlsVisible && infoAction.checked

        anchors {
            top: parent.top
            right: parent.right
            rightMargin: infoSideBar.shouldShow ? 0 : -width
            bottom: parent.bottom
        }

        Behavior on anchors.rightMargin {
            NumberAnimation {
                duration: Kirigami.Units.longDuration
                easing.type: Easing.InOutQuad
            }
        }

        visible: anchors.rightMargin > -width

        Kirigami.Separator {
            height: parent.height
        }

        Loader {
            id: infoSidebarLoader

            height: parent.height
            width: Math.min(Kirigami.Units.gridUnit * 14, root.width / 2)

            active: visible
            sourceComponent: InfoSidebar {
                extractor: exiv2Extractor
                navigationActions: root.navigationActions
                anchors.fill: parent
            }
        }
    }

    Loader {
        id: infoDrawerLoader
        anchors.fill: parent

        active: Kirigami.Settings.isMobile && infoAction.checked
        visible: active

        sourceComponent: InfoDrawer {
            extractor: exiv2Extractor
            navigationActions: root.navigationActions
        }

        Connections {
            target: infoDrawerLoader.item
            function onClosed() {
                infoAction.checked = false
            }
        }
    }

    // For some reason having MouseArea under ListView on the z axis
    // causes decrementCurrentIndex to change index but not snap to the current item
    // which causes weird desync issues
    // so we place it above instead
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.BackButton | Qt.ForwardButton
        // don't override cursor shape
        cursorShape: undefined

        onClicked: (mouse) => {
            if (mouse.button == Qt.BackButton) {
                previousImageAction.trigger()
            } else if (mouse.button == Qt.ForwardButton) {
                nextImageAction.trigger()
            }
        }
    }

    // Not a QQC2 ToolBar because those block mouse input
    FocusScope {
        id: hoverToolBar
        z: 1
        visible: !Kirigami.Settings.isMobile && (slideshowManager.running || !root.mainWindow.controlsVisible)
        width: parent.width
        implicitWidth: background.implicitWidth
        implicitHeight: background.implicitHeight
        Kirigami.Theme.colorSet: root.mainWindow.controlsVisible ?
            Kirigami.Theme.Window : Kirigami.Theme.Header
        Kirigami.Theme.inherit: false
        Kirigami.ShadowedRectangle {
            id: background
            visible: root.mainWindow.controlsVisible || hoverHandler.hovered || y > -height
            y: if (root.mainWindow.controlsVisible || hoverHandler.hovered) {
                -implicitHeight
            } else {
                -height
            }
            Behavior on y {
                enabled: !root.mainWindow.controlsVisible || hoverHandler.hovered
                NumberAnimation {
                    property: "y"
                    duration: Kirigami.Units.shortDuration
                    easing.type: Easing.OutCubic
                }
            }
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(implicitWidth, parent.width)
            height: implicitHeight * 2
            implicitWidth: row.implicitWidth + Kirigami.Units.smallSpacing * 2
            implicitHeight: row.implicitHeight
            radius: 3
            color: Kirigami.Theme.backgroundColor
            shadow.color: Qt.rgba(0,0,0,0.2)
            shadow.size: 9
            shadow.yOffset: 2
            // Prevent non-hover mouse events from passing through
            TapHandler {}
            WheelHandler {}
            RowLayout {
                id: row
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: Kirigami.Units.smallSpacing
                anchors.rightMargin: Kirigami.Units.smallSpacing
                spacing: Kirigami.Units.smallSpacing
                QQC2.Label {
                    visible: slideshowManager.running
                    text: i18nc("@label:spinbox Slideshow image changing interval", "Slideshow interval:")
                    Layout.leftMargin: Kirigami.Units.largeSpacing
                }
                // Reset the spinbox whenever visibility changes.
                // QQC2 SpinBox doesn't have a good way to reset the displayText.
                Loader {
                    visible: slideshowManager.running
                    active: visible
                    sourceComponent: QQC2.SpinBox {
                        id: intervalSpinBox
                        from: 1
                        // limited to hundreds for now because I don't want
                        // to deal with regexing for locale formatted numbers
                        to: 999
                        value: Koko.Config.nextImageInterval
                        editable: true
                        textFromValue: (value) => i18ncp("Slideshow image changing interval",
                                                         "1 second", "%1 seconds", value)
                        valueFromText: (text) => {
                            const match = text.match(/\d{1,3}/)
                            return match !== null ? match[0] : intervalSpinBox.value
                        }
                        TextMetrics {
                            id: intervalMetrics
                            text: intervalSpinBox.textFromValue(intervalSpinBox.to)
                        }
                        wheelEnabled: true
                        contentItem: QQC2.TextField {
                            property int oldCursorPosition: cursorPosition
                            implicitWidth: intervalMetrics.width + leftPadding + rightPadding
                            implicitHeight: Math.ceil(contentHeight) + topPadding + bottomPadding
                            palette: intervalSpinBox.palette
                            leftPadding: intervalSpinBox.spacing
                            rightPadding: intervalSpinBox.spacing
                            topPadding: 0
                            bottomPadding: 0
                            font: intervalSpinBox.font
                            color: palette.text
                            selectionColor: palette.highlight
                            selectedTextColor: palette.highlightedText
                            horizontalAlignment: Qt.AlignHCenter
                            verticalAlignment: Qt.AlignVCenter
                            readOnly: !intervalSpinBox.editable
                            validator: intervalSpinBox.validator
                            inputMethodHints: intervalSpinBox.inputMethodHints
                            selectByMouse: true
                            background: null
                            // Trying to mimic some of QSpinBox's behavior with suffixes
                            onTextChanged: if (!inputMethodComposing) {
                                const valueText = intervalSpinBox.valueFromText(text).toString()
                                const valueIndex = intervalSpinBox.displayText.indexOf(valueText)
                                if (valueIndex >= 0) {
                                    cursorPosition = Math.min(Math.max(valueIndex, oldCursorPosition), valueIndex + valueText.length)
                                }
                            }
                            Component.onCompleted: oldCursorPosition = cursorPosition
                        }
                        // Can't just use a binding because modifying the text
                        // elsewhere will break bindings.
                        onValueChanged: {
                            contentItem.oldCursorPosition = contentItem.cursorPosition
                            contentItem.text = displayText
                        }
                        onValueModified: {
                            Koko.Config.nextImageInterval = value;
                            Koko.Config.save();
                        }
                        Layout.rightMargin: Kirigami.Units.largeSpacing
                    }
                }
                QQC2.CheckBox {
                    visible: slideshowManager.running
                    text: i18nc("@option:check", "Loop")
                    checked: Koko.Config.loopImages
                    onToggled: {
                        Koko.Config.loopImages = checked;
                        Koko.Config.save();
                    }
                }
                QQC2.CheckBox {
                    visible: slideshowManager.running
                    text: i18nc("@option:check", "Randomize")
                    checked: Koko.Config.randomizeImages
                    onToggled: {
                        Koko.Config.randomizeImages = checked;
                        Koko.Config.save();
                    }
                }
                QQC2.ToolButton {
                    implicitHeight: Math.max(implicitBackgroundHeight + topInset + bottomInset,
                                             implicitContentHeight + topPadding + bottomPadding)
                    visible: slideshowManager.running
                    icon.name: "media-playback-stop"
                    text: i18n("Stop Slideshow")
                    onClicked: slideshowManager.stop()
                    topInset: Kirigami.Units.smallSpacing
                    bottomInset: Kirigami.Units.smallSpacing
                    Layout.fillHeight: true
                }
                QQC2.ToolButton {
                    implicitHeight: Math.max(implicitBackgroundHeight + topInset + bottomInset,
                                             implicitContentHeight + topPadding + bottomPadding)
                    visible: !root.mainWindow.controlsVisible
                    icon.name: "visibility"
                    text: i18n("Show All Controls")
                    onClicked: root.mainWindow.controlsVisible = true
                    topInset: Kirigami.Units.smallSpacing
                    bottomInset: Kirigami.Units.smallSpacing
                    Layout.fillHeight: true
                }
            }
        }
        HoverHandler {
            id: hoverHandler
            margin: parent.implicitHeight/2
        }
    }

    // Slideshow handling for mobile devices
    MouseArea {
        acceptedButtons: Qt.LeftButton
        anchors.fill: parent
        enabled: Kirigami.Settings.isMobile && slideshowManager.running
        onClicked: mobileSlideshowConfig.open()
    }

    Kirigami.Dialog {
        id: mobileSlideshowConfig
        preferredWidth: Kirigami.Units.gridUnit * 20
        title: "Slideshow"

        customFooterActions: [
            Kirigami.Action {
                text: slideshowManager.running ? i18nc("@action: button", "Stop") : i18nc("@action: button","Start")
                icon.name: slideshowManager.running ? "media-playback-stop" : "media-playback-start"
                onTriggered: {
                    mobileSlideshowConfig.close();
                    if (slideshowManager.running) {
                        slideshowManager.stop()
                    } else {
                        slideshowManager.start()

                    }
                    mobileSlideshowConfig.close();
                }
            }
        ]

        ColumnLayout {
            RowLayout {
                Layout.leftMargin: Kirigami.Units.mediumSpacing
                QQC2.Label {
                    text: i18nc("@label:Slideshow image changing interval", "Interval:")
                }
                TextInput {
                    maximumLength: 2
                    validator: IntValidator { bottom: 1; top:99 }
                    text: Koko.Config.nextImageInterval
                    onActiveFocusChanged: { if (focus) selectAll() }
                    onTextEdited: {
                        Koko.Config.nextImageInterval = text;
                        Koko.Config.save();
                    }
                }
                QQC2.Label {
                    text: i18n("seconds")
                }
            }
            QQC2.CheckBox {
                Layout.leftMargin: Kirigami.Units.mediumSpacing
                text: i18nc("@option:check", "Loop")
                checked: Koko.Config.loopImages
                onToggled: {
                    Koko.Config.loopImages = checked
                    Koko.Config.save()
                }
            }
            QQC2.CheckBox {
                Layout.leftMargin: Kirigami.Units.mediumSpacing
                text: i18nc("@option:check", "Randomize")
                checked: Koko.Config.randomizeImages
                onToggled: {
                    Koko.Config.randomizeImages = checked
                    Koko.Config.save()
                }
            }
        }
    }

    Shortcut {
        sequences: [StandardKey.ZoomOut]
        context: Qt.WindowShortcut
        enabled: root.visible && zoomOutButton.enabled
        onActivated: zoomBar.zoomOut()
    }

    Shortcut {
        sequences: [StandardKey.ZoomIn]
        context: Qt.WindowShortcut
        enabled: root.visible && zoomInButton.enabled
        onActivated: zoomBar.zoomIn()
    }

    Shortcut {
        sequence: "F11"
        context: Qt.WindowShortcut
        enabled: root.visible
        onActivated: fullscreenAction.trigger()
    }

    Component {
        id: mediaViewContextMenu
        MediaViewContextMenu {}
    }
}
