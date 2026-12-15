/*
 * SPDX-FileCopyrightText: (C) 2015 Vishesh Handa <vhanda@kde.org>
 * SPDX-FileCopyrightText: (C) 2017 Atul Sharma <atulsharma406@gmail.com>
 * SPDX-FileCopyrightText: (C) 2017 Marco Martin <mart@kde.org>
 * SPDX-FileCopyrightText: (C) 2021 Noah Davis <noahadvs@gmail.com>
 * SPDX-FileCopyrightText: (C) 2021 Mikel Johnson <mikel5764@gmail.com>
 * SPDX-FileCopyrightText: (C) 2021 Arjen Hiemstra <ahiemstra@heimr.nl>
 *
 * SPDX-License-Identifier: LGPL-2.1-only OR LGPL-3.0-only OR LicenseRef-KDE-Accepted-LGPL
 */

import QtQuick
import org.kde.koko

BaseImageDelegate {
    id: root

    readonly property alias pageIndex: image.currentFrame
    readonly property alias pageCount: image.frameCount
    property real pageZoom: -1
    property bool requestingPage: false

    zoomOnLoad: pageZoom >= 0 ? pageZoom : (Config.rememberZoom ? State.zoom : 0)
    onIsCurrentChanged: {
        if (!isCurrent) {
            pageZoom = -1;
        }
    }

    function stepPage(step: int): void {
        const page = image.currentFrame + step;
        if (root.isCurrent && root.loaded && page >= 0 && page < image.frameCount) {
            root.pageZoom = root.autoFit ? 0 : root.zoomFactor;
            root.requestingPage = true;
            image.currentFrame = page;
            root.requestingPage = false;
        }
    }

    loaded: !requestingPage && image.status === Image.Ready
    loading: image.status == Image.Loading

    sourceWidth: image.implicitWidth
    sourceHeight: image.implicitHeight

    Image {
        id: image

        anchors.fill: parent

        source: root.source
        asynchronous: root.preferAsync
        cache: false

        fillMode: Image.PreserveAspectFit

        // Only stop being smooth at >= 400% (matches Gwenview)
        // NOTE: Image documentation for `smooth` says that "If the image is displayed at its
        // natural size, this property has no visual or performance effect."
        // This is demonstrably untrue in Qt 6.12, where the image gets blurry at 100% anyway.
        // QTBUG-152525: if fixed, consider removing the zoom factor ~= 1 exception.
        smooth: root.zoomFactor < 4 && Math.abs(root.zoomFactor - 1) > 0.000001
        // NOTE: mipmap has no effect at >= 100%, but should stay enabled as changes cause the
        // image to reload, showing a black frame unless retainWhileLoading is true, but reloading
        // the image is undesirable and it also causes noisy warning output: "Mipmap settings
        // changed without having image data available."
        mipmap: true

        autoTransform: true
        colorSpace: DisplayColorSpace.colorSpace
    }
}

