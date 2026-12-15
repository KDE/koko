/*
 * SPDX-FileCopyrightText: 2015 Vishesh Handa <vhanda@kde.org>
 * SPDX-FileCopyrightText: 2017 Atul Sharma <atulsharma406@gmail.com>
 * SPDX-FileCopyrightText: 2017 Marco Martin <mart@kde.org>
 * SPDX-FileCopyrightText: 2021 Carl Schwan <carlschwan@kde.org>
 *
 * SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
 */

import QtQuick
import QtQml
import QtQuick.Window
import org.kde.koko as Koko
import org.kde.photos.thumbnails as KokoThumbnails

Loader {
    id: loader

    required property int index
    required property url url
    readonly property alias type: info.type
    readonly property alias mimeType: info.mimeType
    readonly property alias pageNavigationUnit: info.pageNavigationUnit
    readonly property bool isCurrent: loader.ListView.isCurrentItem
    readonly property RasterImageDelegate rasterItem: status === Loader.Ready && item?.source === info.localSource
        ? (item as RasterImageDelegate) : null
    readonly property bool supportsPageNavigation: info.status === Koko.FileInfo.Ready
        && pageNavigationUnit !== Koko.FileInfo.NoPageNavigation && (rasterItem?.pageCount ?? 0) > 1
    readonly property bool canEdit: info.status === Koko.FileInfo.Ready
        && rasterItem?.loaded === true && rasterItem.pageCount === 1

    onIsCurrentChanged: {
        if (!isCurrent && rasterItem && rasterItem.pageIndex > 0) {
            // A neighboring delegate can stay loaded, even during an asynchronous page change.
            source = "";
            setSource(info.delegateSource, info.initialProperties);
        }
    }

    readonly property bool dragging: item && item.dragging
    readonly property bool interactive: item && item.interactive

    width: ListView.view ? ListView.view.width : 0
    height: ListView.view ? ListView.view.height : 0

    property bool supportsVideo: true


    // Don't load images that are not going to be visible.
    active: visible
    onActiveChanged: {
        if (active && info.status === Koko.FileInfo.Ready && info.delegateSource) {
            setSource(info.delegateSource, info.initialProperties);
        }
    }

    asynchronous: true

    Koko.FileInfo {
        id: info

        source: loader.url

        // The loader can become active either before or after metadata arrives.
        property var initialProperties
        property url delegateSource

        onInfoChanged: updateDelegate()
        onStatusChanged: updateDelegate()
        function updateDelegate(): void {
            if (status !== Koko.FileInfo.Ready) {
                loader.source = "";
                return;
            }

            let delegate = "";
            let properties = {
                source: Qt.binding(() => info.localSource),
                isCurrent: Qt.binding(() => loader.isCurrent),
                mainWindow: root.mainWindow,
                zoomToFill: Qt.binding(() => root.zoomToFill),
                preferAsync: loader.asynchronous
            };

            switch (type) {
            case Koko.FileInfo.VideoType:
                if (!loader.supportsVideo) {
                    break;
                }
                properties.autoplay = false;
                properties.slideShow = slideshowManager;
                delegate = Qt.resolvedUrl("VideoDelegate.qml");
                break;
            case Koko.FileInfo.VectorImageType:
                delegate = Qt.resolvedUrl("VectorImageDelegate.qml");
                break;
            case Koko.FileInfo.AnimatedImageType:
                delegate = Qt.resolvedUrl("AnimatedImageDelegate.qml");
                break;
            case Koko.FileInfo.RasterImageType:
                // Keep each Image tied to one file so its currentFrame cannot leak on reuse.
                properties.source = localSource;
                delegate = Qt.resolvedUrl("RasterImageDelegate.qml");
                break;
            default:
                console.warn("Unknown file type for URL", loader.url);
                break;
            }

            if (delegate) {
                const reloadRaster = type === Koko.FileInfo.RasterImageType
                    && initialProperties?.source !== properties.source;
                initialProperties = properties;
                delegateSource = delegate;
                if (reloadRaster || loader.source !== delegateSource) {
                    loader.source = "";
                    if (loader.active) {
                        loader.setSource(delegateSource, initialProperties);
                    }
                }
            } else {
                initialProperties = {};
                delegateSource = "";
                loader.source = "";
            }
        }
    }
}
