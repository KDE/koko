/*
 * SPDX-FileCopyrightText: (C) 2017 Atul Sharma <atulsharma406@gmail.com>
 *
 * SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
 */

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Window

import org.kde.config as Config
import org.kde.kirigami as Kirigami
import org.kde.kirigami.actioncollection as AC
import org.kde.kquickcontrolsaddons as KQA
import org.kde.koko as Koko
import org.kde.photos.thumbnails as KokoThumbnails

Kirigami.ApplicationWindow {
    id: root

    readonly property int sidebarWidth: Kirigami.Units.gridUnit * 14

    property QtObject navigationActions: Koko.NavigationActions {}

    readonly property QtObject configurationView: Koko.PhotosConfigurationView {
        window: root
    }

    // Update gallery folder icons on color palette changes
    // Dummy property referencing palette seems to be needed to actually activate handling of onPaletteChanged
    // For reference: https://invent.kde.org/multimedia/elisa/-/merge_requests/782
    readonly property bool dummyHasPalette: (palette !== null)
    onPaletteChanged: KokoThumbnails.ThumbnailManager.dropThumbnails();

    Config.WindowStateSaver {
        configGroupName: "MainWindow"
    }

    ActionCollection {
        pageRow: root.pageStack
    }

    title: pageStack?.layers.currentItem?.title ?? pageStack?.currentItem?.title ?? ""

    pageStack {
        globalToolBar {
            canContainHandles: true
            style: Kirigami.ApplicationHeaderStyle.ToolBar
            showNavigationButtons: Kirigami.ApplicationHeaderStyle.ShowBackButton;
        }
        popHiddenPages: true

        columnView.columnResizeMode: Kirigami.ColumnView.SingleColumn
        columnView.onVisibleChanged: root.updateGlobalDrawer()
        leftSidebar: root.globalDrawer
    }

    minimumWidth: Kirigami.Units.gridUnit * 15
    minimumHeight: Kirigami.Units.gridUnit * 20

    function switchApplicationPage(page: Kirigami.Page): Kirigami.Page {
        if (!page || root.pageStack.currentItem === page) {
            return page as Kirigami.Page;
        }

        root.pageStack.clear();
        root.pageStack.push(page);

        return root.pageStack.currentItem as Kirigami.Page;
    }

    function openPlacesPage(): void {
        if (placesView === null) {
            const component = Qt.createComponent("org.kde.koko", "PlacesPage");
            if (component.status === Component.Error) {
                console.error(component.errorString());
                return;
            }

            const page = component.createObject(root, {
                title: i18nc("@title", "Places"),
                navigationActions: root.navigationActions,
                mainWindow: root
            });

            placesView = switchApplicationPage(page);
        } else {
            switchApplicationPage(placesView);
        }
        placesOpened();
    }

    function updateGlobalDrawer(): void {
        if (globalDrawer) {
            globalDrawer.drawerOpen = !globalDrawer.modal;
        }
    }

    signal settingsOpened(bool isPage)
    signal placesOpened()

    property var galleryPage: null
    property var placesView: null

    Connections {
        target: root.navigationActions

        function onNavigate(modelType, path) : void {
            root.navigate(modelType, path);
        }
    }

    function navigate(modelType, path): void {
        let targetModel;

        switch (modelType) {
            case Koko.NavigationActions.OpenModel:
                targetModel = Koko.GalleryOpenModel;
                break;
            case Koko.NavigationActions.FolderModel:
                targetModel = galleryFolderModel;
                break;
            case Koko.NavigationActions.FavoritesModel:
                targetModel = galleryFavoritesModel;
                break;
            case Koko.NavigationActions.AllImagesModel:
                targetModel = galleryAllImagesModel;
                break;
            case Koko.NavigationActions.LocationModel:
                targetModel = galleryLocationModel;
                break;
            case Koko.NavigationActions.TimeModel:
                targetModel = galleryTimeModel;
                break;
            case Koko.NavigationActions.TagsModel:
                targetModel = galleryTagsModel;
                break;
            default:
                return;
        }

        if (root.galleryPage === null || root.galleryPage !== pageStack.currentItem || root.galleryPage.galleryModel !== targetModel) {
            // Create a new page

            if (targetModel instanceof Koko.AbstractNavigableGalleryModel) {
                targetModel.path = path;
            }

            const component = Qt.createComponent("org.kde.koko", "GalleryPage");
            if (component.status === Component.Error) {
                console.error(component.errorString());
                return;
            }

            root.galleryPage = component.createObject(root, {
                navigationActions: root.navigationActions,
                mainWindow: root,
                galleryModel: targetModel
            })

            root.galleryPage = switchApplicationPage(root.galleryPage);
            // Give an arbitrary size to the album view:
            // Otherwise it won't get laid out when invisible when the app is started with an image
            // as parameter and its size will stay 0,0
            // When this happen, seems that GridView is trying to instantiate every single
            // delegate, leading to possible long freezes in the app
            root.galleryPage.width = 200
            root.galleryPage.height = 200
        } else {
            // Use existing page

            // Do not preserve history for OpenModel, which will have changed
            let preserveHistory = (modelType === Koko.NavigationActions.OpenModel);

            root.galleryPage.navigate(path, preserveHistory);
        }

        root.galleryPage.gridViewItem.forceActiveFocus();
    }

    function openWith(): void {
        switch (Koko.GalleryOpenModel.mode) {
            case Koko.GalleryOpenModel.OpenNone:
                return;

            case Koko.GalleryOpenModel.OpenFolder:
                root.navigate(Koko.NavigationActions.FolderModel, Koko.GalleryOpenModel.urlToOpen);
                return;

            case Koko.GalleryOpenModel.OpenImage:
                root.navigate(Koko.NavigationActions.FolderModel, Koko.DirModelUtils.directoryOfUrl(Koko.GalleryOpenModel.urlToOpen));
                root.galleryPage.openMediaViewPage(Koko.GalleryOpenModel.urlToOpen);
                return;

            case Koko.GalleryOpenModel.OpenMultiple:
                root.navigate(Koko.NavigationActions.OpenModel, []);
                return;
        }
    }

    Koko.GalleryFolderModel {
        id: galleryFolderModel
    }

    Koko.GalleryFavoritesModel {
        id: galleryFavoritesModel
    }

    Koko.GalleryAllImagesModel {
        id: galleryAllImagesModel
    }

    Koko.GalleryLocationModel {
        id: galleryLocationModel
    }

    Koko.GalleryTimeModel {
        id: galleryTimeModel
    }

    Koko.GalleryTagsModel {
        id: galleryTagsModel
    }

    Connections {
        target: Koko.GalleryOpenModel
        function onUpdated(): void {
            root.openWith();
        }
    }

    contextDrawer: Kirigami.Settings.isMobile ? contextDrawerComponent.createObject(root) : null
    wideScreen: width >= root.pageStack.defaultColumnWidth + root.sidebarWidth

    Component {
        id: contextDrawerComponent

        Kirigami.ContextDrawer {}
    }

    Loader {
        onItemChanged: root.globalDrawer = item
        active: !Kirigami.Settings.isMobile || root.wideScreen
        onActiveChanged: {
            if (item) {
                updateGlobalDrawer();
            }
        }
        sourceComponent: Sidebar {
            mainWindow: root
            navigationActions: root.navigationActions
            sidebarWidth: root.sidebarWidth
        }
    }

    footer: BottomNavBar {
        mainWindow: root
    }

    Koko.NotificationManager {
        id: notificationManager
    }

    KQA.Clipboard {
        id: clipboard
    }

    Component.onCompleted: {
        // Initialize window or config
        root.visibility = Koko.Config.visibility
        root.controlsVisible = Koko.Config.controlsVisible
        pageStack.contentItem.columnResizeMode = Kirigami.ColumnView.SingleColumn

        // move mobile handles to toolbar
        pageStack.globalToolBar.canContainHandles = true;

        root.pageStack.clear();
        root.pageStack.layers.clear();

        // Suppress layer pushEnter animation whilst pushing initial content…
        pageStack.layers.pushEnter.enabled = false;

        if (Koko.GalleryOpenModel.mode === Koko.GalleryOpenModel.OpenNone) {
            root.navigationActions.goHome();
        } else {
            root.openWith();
        }

        // …and restore it
        pageStack.layers.pushEnter.enabled = true;
    }
}
