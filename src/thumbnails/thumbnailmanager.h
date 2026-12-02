/*
 *  SPDX-FileCopyrightText: 2025 Oliver Beard <olib141@outlook.com>
 *
 *  SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
 */

#pragma once

#include <QCache>

#include <KIO/PreviewJob>

#include "thumbnailitem.h"

class ThumbnailManager : public QObject
{
    Q_OBJECT
    QML_SINGLETON
    QML_ELEMENT

public:
    static ThumbnailManager *instance();

    static ThumbnailManager *create(QQmlEngine *, QJSEngine *engine);

    void requestThumbnail(ThumbnailItem *item, const KFileItem &fileItem, const QSize &size);

    Q_INVOKABLE void dropThumbnail(const QUrl &imageUrl);
    Q_INVOKABLE void dropThumbnails();

Q_SIGNALS:
    void droppedThumbnail(const QUrl &url);
    void droppedThumbnails();

private:
    explicit ThumbnailManager(QObject *parent = nullptr);

    struct CacheKey {
        KFileItem fileItem;
        QSize thumbnailSize;

        bool operator==(const CacheKey &other) const
        {
            return fileItem == other.fileItem && thumbnailSize == other.thumbnailSize;
        }
    };
    friend size_t qHash(const ThumbnailManager::CacheKey &, size_t) noexcept;

    struct QueueEntry {
        QPointer<ThumbnailItem> item;
        CacheKey cacheKey;
    };

    struct JobEntry {
        QList<QPointer<ThumbnailItem>> items;
        CacheKey cacheKey;
        KIO::PreviewJob *previewJob;
    };

    void sortQueueLater();
    void generateLater();
    void sortQueue();
    void generate();
    void finishJob(KIO::PreviewJob *job, std::optional<QImage> image);

    bool m_sortQueued = false;
    bool m_generateQueued = false;

    QList<QueueEntry> m_thumbnailQueue;
    QList<JobEntry> m_thumbnailJobs;
    QCache<CacheKey, QImage> m_thumbnailCache;
};

inline size_t qHash(const ThumbnailManager::CacheKey &key, size_t seed) noexcept
{
    return qHashMulti(seed, key.fileItem, key.thumbnailSize.width(), key.thumbnailSize.height());
}
