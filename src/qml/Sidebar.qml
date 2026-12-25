/*
 * SPDX-FileCopyrightText: (C) 2017 Atul Sharma <atulsharma406@gmail.com>
 *
 * SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
 */

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2

import org.kde.kirigami as Kirigami
import org.kde.kirigami.actioncollection as AC
import org.kde.kirigamiaddons.delegates as Delegates

import org.kde.coreaddons as CoreAddons

import org.kde.koko as Koko

Kirigami.OverlayDrawer {
    id: root

    required property Kirigami.ApplicationWindow mainWindow
    required property Koko.NavigationActions navigationActions
    required property int sidebarWidth
    readonly property var galleryModel: mainWindow.galleryPage?.galleryModel ?? null

    edge: Application.layoutDirection == Qt.RightToLeft ? Qt.RightEdge : Qt.LeftEdge
    handleVisible: modal && mainWindow.pageStack.layers.depth < 2

    // Autohiding behavior
    modal: !mainWindow.wideScreen
    onModalChanged: drawerOpen = !modal && mainWindow.pageStack.layers.depth < 2

    leftPadding: 0
    rightPadding: 0
    topPadding: 0
    bottomPadding: 0

    interactiveResizeEnabled: true

    collapsed: Koko.State.drawerCollapsed
    collapsible: true
    collapsedSize: sidebarNavigationEntries.implicitWidth + (collapsed && scrollView.QQC2.ScrollBar.vertical.visible ? scrollView.QQC2.ScrollBar.vertical.width : 0)

    onCollapsedChanged: {
        Koko.State.drawerCollapsed = collapsed;
        Koko.State.save();
    }

    onPreferredSizeChanged: {
        Koko.State.drawerSize = preferredSize;
        Koko.State.save();
    }

    // This makes the sidebar header separator look like a discrete item
    readonly property alias header: sidebarHeader

    // Place
    contentItem: ColumnLayout {
        id: column

        spacing: 0

        Kirigami.AbstractApplicationHeader {
            id: sidebarHeader
            Layout.fillWidth: true

            RowLayout {
                anchors.fill: parent

                spacing: Kirigami.Units.smallSpacing

                Kirigami.Heading {
                    // Align with sidebar ListSectionHeader margins, which is smallSpacing + mediumSpacing
                    Layout.leftMargin: Kirigami.Units.smallSpacing
                    Layout.fillWidth: true

                    text: i18n("Places")
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    visible: !root.collapsed
                }

                QQC2.ToolButton {
                    id: menuButton

                    icon.name: "application-menu"

                    QQC2.ToolTip.text: i18nc("@info:tooltip", "Show menu")
                    QQC2.ToolTip.visible: hovered && !mainMenu.visible
                    QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay

                    onPressed: mainMenu.open()
                    down: pressed || mainMenu.visible
                    Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter

                    QQC2.Menu {
                        id: mainMenu
                        y: menuButton.height

                        Kirigami.Action {
                            AC.ActionCollection.action: "Preferences"
                            AC.ActionCollection.collection: "org.kde.globalactions"
                            onTriggered: root.mainWindow.pageStack.pushDialogLayer(root.mainWindow.configurationView)
                        }

                        Kirigami.Action {
                            AC.ActionCollection.action: "FindAction"
                            AC.ActionCollection.collection: "org.kde.globalactions"
                        }

                        QQC2.MenuSeparator {}

                        Kirigami.Action {
                            AC.ActionCollection.action: "AboutApp"
                            AC.ActionCollection.collection: "org.kde.globalactions"
                        }

                        Kirigami.Action {
                            AC.ActionCollection.action: "AboutKDE"
                            AC.ActionCollection.collection: "org.kde.globalactions"
                        }

                        Kirigami.Action {
                            AC.ActionCollection.action: "Donate"
                            AC.ActionCollection.collection: "org.kde.globalactions"
                        }

                        Kirigami.Action {
                            AC.ActionCollection.action: "ReportBug"
                            AC.ActionCollection.collection: "org.kde.globalactions"
                        }
                    }
                }
            }
        }

        QQC2.ScrollView {
            id: scrollView
            property var currentlySelectedAction
            property var previouslySelectedAction

            contentWidth: -1
            Layout.fillHeight: true
            Layout.fillWidth: true

            Accessible.role: Accessible.MenuBar

            clip: true

            component PlaceHeading : Kirigami.ListSectionHeader {
                Layout.fillWidth: true
                opacity: !root.collapsed ? 1 : 0
                visible: opacity > 0
                Behavior on opacity {
                    NumberAnimation { duration: Kirigami.Units.longDuration }
                }
            }

            component PlaceItem : QQC2.ItemDelegate {
                id: item
                required property string actionName
                readonly property bool shouldBeChecked: {
                    const pathsEqual = (JSON.stringify(action.fromQAction.data.path) === JSON.stringify(root.galleryModel.path));
                    if (!pathsEqual && action.fromQAction.data.modelType !== Koko.NavigationActions.FavoritesModel) {
                        // GalleryFavoritesModel is excluded because it is not navigable, and has no path
                        return false;
                    }

                    switch (action.fromQAction.data.modelType) {
                        case Koko.NavigationActions.FolderModel:
                            return root.galleryModel instanceof Koko.GalleryFolderModel;
                        case Koko.NavigationActions.FavoritesModel:
                            return root.galleryModel instanceof Koko.GalleryFavoritesModel;
                        case Koko.NavigationActions.LocationModel:
                            return root.galleryModel instanceof Koko.GalleryLocationModel;
                        case Koko.NavigationActions.TimeModel:
                            return root.galleryModel instanceof Koko.GalleryTimeModel;
                        case Koko.NavigationActions.TagsModel:
                            return root.galleryModel instanceof Koko.GalleryTagsModel;
                        default:
                            return false;
                    }
                }
                // Get most of the Kirigami Action and button states from the QAction, but not all
                action: Kirigami.Action {
                    checked: item.shouldBeChecked
                    AC.ActionCollection.collection: "org.kde.koko.navigation"
                    AC.ActionCollection.action: item.actionName
                    enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                highlighted: checked || down || fileDropArea.containsDrag
                // automatically unchecks when another is checked,
                // but don't assume that its impossible to uncheck all
                autoExclusive: true
                Layout.fillWidth: true
                Keys.onDownPressed: nextItemInFocusChain().forceActiveFocus(Qt.TabFocusReason)
                Keys.onUpPressed: nextItemInFocusChain(false).forceActiveFocus(Qt.TabFocusReason)
                Accessible.role: Accessible.MenuItem
                // When these actions are checked elsewhere, it needs to be communicated here
                // Connections {
                //     target: item.placeAction
                //     function onToggled(checked: bool) : void {
                //         item.checked = checked ? checked : Qt.binding(() => item.shouldBeChecked)
                //     }
                // }

                Koko.FileDropArea {
                    id: fileDropArea
                    anchors.fill: parent

                    window: Window.window
                    rootUrl: enabled ? action.fromQAction.data.path : ""
                    enabled: action.fromQAction.data.modelType === Koko.NavigationActions.FolderModel
                }
            }

            ColumnLayout {
                spacing: 1
                width: scrollView.availableWidth
                PlaceHeading {
                    text: i18n("Folders")
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "Pictures")
                    actionName: "place_pictures"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "Videos")
                    visible: Koko.Config.mediaTypes === Koko.Config.ImagesAndVideos
                    actionName: "place_videos"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    icon.name: "folder-cloud"
                    text: i18nc("@action:button Navigation entry in sidebar", "Network")
                    actionName: "place_remote"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    icon.name: "user-trash-symbolic"
                    text: i18nc("@action:button Navigation entry in sidebar", "Trash")
                    actionName: "place_trash"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceHeading {
                    text: i18n("Collections")
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "Favorites")
                    actionName: "place_favorites"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "All media")
                    actionName: "place_all"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceHeading {
                    opacity: !root.collapsed ? 1 : 0
                    visible: savedFoldersRepeater.count > 0 && opacity > 0
                    Behavior on opacity {
                        NumberAnimation { duration: Kirigami.Units.longDuration }
                    }
                    text: i18nc("@title:group", "Bookmarks")
                }
                Repeater {
                    id: savedFoldersRepeater
                    model: root.navigationActions.savedFolders
                    PlaceItem {
                        id: delegate
                        required property var modelData
                        actionName: modelData
                    }
                }
                PlaceHeading {
                    text: i18n("Locations")
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "Countries")
                    actionName: "place_countries"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "States")
                    actionName: "place_states"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "Cities")
                    actionName: "place_cities"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceHeading {
                    text: i18n("Time")
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "Years")
                    actionName: "place_years"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "Months")
                    actionName: "place_months"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "Weeks")
                    actionName: "place_weeks"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    text: i18nc("@action:button Navigation entry in sidebar", "Days")
                    actionName: "place_days"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                }
                PlaceItem {
                    id: sidebarNavigationEntries
                    text: ""
                    actionName: "place_days"
                    action.enabled: root.mainWindow.pageStack.layers.depth === 1
                    visible: false
                }
                PlaceHeading {
                    text: i18n("Tags")
                    opacity: !root.collapsed ? 1 : 0
                    visible: tagRepeater.count > 0 && opacity > 0
                    Behavior on opacity {
                        NumberAnimation { duration: Kirigami.Units.longDuration }
                    }
                }
                Repeater {
                    id: tagRepeater
                    model: root.navigationActions.tags
                    PlaceItem {
                        id: placeItem

                        required property var modelData
                        actionName: modelData
                    }
                }
            }
        }
        QQC2.ToolBar {
            position: QQC2.ToolBar.Footer
            Layout.fillWidth: true
            visible: !root.modal

            QQC2.ToolButton {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter

                icon.name: root.collapsed ? "sidebar-expand" : "sidebar-collapse"
                text: root.collapsed ? "" : i18nc("@info: button's text", "Hide sidebar")

                QQC2.ToolTip.text: root.collapsed ? i18nc("@info: tooltip", "Show sidebar") : i18nc("@info: tooltip", "Hide sidebar")
                QQC2.ToolTip.visible: hovered || activeFocus
                QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay

                onPressed: root.collapsed = !root.collapsed
            }
        }
    }
    Component.onCompleted: {
        root.preferredSize = Koko.State.drawerSize;
    }
}
