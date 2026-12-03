/*
 *  SPDX-FileCopyrightText: 2025 Oliver Beard <olib141@outlook.com>
 *
 *  SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
 */

#include <QPainter>
#include <QQuickWindow>

#include "thumbnailmanager.h"

#include "thumbnailitem.h"

ThumbnailItem::ThumbnailItem(QQuickItem *parent)
    : QQuickPaintedItem(parent)
    , m_priority(std::numeric_limits<int>::max())
    , m_thumbnailReady(false)
{
    setFlag(ItemHasContents, true);

    // If an image has changed, we must re-request the thumbnail
    connect(ThumbnailManager::instance(), &ThumbnailManager::droppedThumbnail, this, [this](const QUrl &url) {
        if (m_fileItem.url() == url) {
            m_fileItem.refresh();
            ThumbnailManager::instance()->requestThumbnail(this, m_fileItem, m_thumbnailSize);
        }
    });
    connect(ThumbnailManager::instance(), &ThumbnailManager::droppedThumbnails, this, [this]() {
        m_fileItem.refresh();
        ThumbnailManager::instance()->requestThumbnail(this, m_fileItem, m_thumbnailSize);
    });
}

ThumbnailItem::~ThumbnailItem() = default;

KFileItem ThumbnailItem::fileItem() const
{
    return m_fileItem;
}

void ThumbnailItem::setFileItem(const KFileItem &fileItem)
{
    if (m_fileItem == fileItem) {
        return;
    }

    m_fileItem = fileItem;
    Q_EMIT fileItemChanged();

    // Remove current thumbnail
    setThumbnail(QImage(), QUrl());

    ThumbnailManager::instance()->requestThumbnail(this, m_fileItem, m_thumbnailSize);
}

int ThumbnailItem::priority() const
{
    return m_priority;
}

void ThumbnailItem::setPriority(int priority)
{
    if (priority < 0) {
        priority = std::numeric_limits<int>::max();
    }

    if (m_priority == priority) {
        return;
    }

    m_priority = priority;
    Q_EMIT priorityChanged();
}

bool ThumbnailItem::thumbnailReady() const
{
    return m_thumbnailReady;
}

void ThumbnailItem::setThumbnail(const QImage &image, const QUrl &url)
{
    if (!image.isNull() && url != fileItem().url()) {
        // Ignore setting image for non-matching URL (probably an old request)
        return;
    }

    m_image = image;
    updatePaintedRect();
    update();

    if (m_thumbnailReady != !m_image.isNull()) {
        m_thumbnailReady = !m_image.isNull();
        Q_EMIT thumbnailReadyChanged();
    }
}

void ThumbnailItem::paint(QPainter *painter)
{
    if (m_image.isNull()) {
        return;
    }

    painter->save();
    painter->setRenderHint(QPainter::Antialiasing, smooth());
    painter->setRenderHint(QPainter::SmoothPixmapTransform, smooth());

    painter->drawImage(m_paintedRect, m_image, m_image.rect());

    painter->restore();
}

void ThumbnailItem::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry)
{
    QQuickPaintedItem::geometryChange(newGeometry, oldGeometry);
    updatePaintedRect();
    updateThumbnailSize();
}

void ThumbnailItem::itemChange(QQuickItem::ItemChange change, const QQuickItem::ItemChangeData &value)
{
    if (change == QQuickItem::ItemDevicePixelRatioHasChanged) {
        updateThumbnailSize(value.realValue);
    }

    return QQuickItem::itemChange(change, value);
}

void ThumbnailItem::updatePaintedRect()
{
    if (m_image.isNull()) {
        return;
    }

    QRectF boundingRect = this->boundingRect();
    QSize imageSize = m_image.size();

    QSizeF scaled(imageSize);

    // NOTE:
    // KIO::PreviewJob returns an image smaller than the bounds when the aspect ratio is not square.
    // For example, a 128x128 thumbnail of an image that is 768x256 (3:1) returns a thumbnail of size
    // 128x42.

    // Previously, updateThumbnailSize doubled the requested thumbnail size:
    //     const QSize thumbnailSize = (size() * devicePixelRatio * 2).toSize();
    // It did this to show the center of an image up to a 2:1 aspect ratio, but this wastes memory and
    // disk space for many thumbnails. We can't ask KIO for a centered preview up to a certain aspect,
    // so we'll just go with KeepAspectRatio, which is what Dolphin previews do anyway. This also makes
    // memory usage predictable (i.e. 128x128 is 64 KiB max with 4 bpp).
    /*
    const Qt::AspectRatioMode aspectRatioMode =
        (boundingRect.width() <= imageSize.width() && boundingRect.height() <= imageSize.height()) ? Qt::KeepAspectRatioByExpanding : Qt::KeepAspectRatio;
    */

    const Qt::AspectRatioMode aspectRatioMode = Qt::KeepAspectRatio;

    scaled.scale(boundingRect.size(), aspectRatioMode);
    QRectF rect(QPointF(0, 0), scaled);
    rect.moveCenter(boundingRect.center());

    if (m_paintedRect != rect) {
        m_paintedRect = rect.toRect();
    }
}

void ThumbnailItem::updateThumbnailSize(qreal devicePixelRatio)
{
    if (devicePixelRatio == 0) {
        const auto window = this->window();
        if (!window) {
            return;
        }

        devicePixelRatio = window->devicePixelRatio();
    }

    // Double size as noted above
    const QSize thumbnailSize = (size() * devicePixelRatio).toSize();
    if (m_thumbnailSize != thumbnailSize) {
        m_thumbnailSize = thumbnailSize;

        ThumbnailManager::instance()->requestThumbnail(this, m_fileItem, m_thumbnailSize);
    }
}

#include "moc_thumbnailitem.cpp"
