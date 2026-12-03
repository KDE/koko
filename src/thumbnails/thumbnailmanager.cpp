/*
 *  SPDX-FileCopyrightText: 2025 Oliver Beard <olib141@outlook.com>
 *
 *  SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
 */

#include <QIcon>

#include "koko_thumbnails_logging.h"
#include "kokoconfig.h"

#include "thumbnailmanager.h"

// How many preview jobs we allow to exist at the same time, so that KIO
// is kept well-fed with thumbnailing work. Best kept low to avoid working
// on too many queued images that might be updated (e.g. during model
// population) or that might be reduced in priority. Currently, it is set
// to the number of kioworkers that are going to chew away at preview
// generation, which is a comfortable value.
static constexpr int s_previewJobLimit = 5;

ThumbnailManager *ThumbnailManager::instance()
{
    static ThumbnailManager *instance = new ThumbnailManager(QCoreApplication::instance());
    return instance;
}

ThumbnailManager *ThumbnailManager::create(QQmlEngine *, QJSEngine *)
{
    return instance();
}

ThumbnailManager::ThumbnailManager(QObject *parent)
    : QObject(parent)
{
    Config *config = Config::self();

    auto updateThumbnailCacheSize = [this, config]() {
        m_thumbnailCache.setMaxCost(static_cast<qsizetype>(config->thumbnailCacheSize()) * 1024 * 1024);
        qCDebug(KOKO_THUMBNAILS_LOG) << "Thumbnail cache max cost set to" << m_thumbnailCache.maxCost();
    };

    updateThumbnailCacheSize();
    connect(config, &Config::ThumbnailCacheSizeChanged, this, updateThumbnailCacheSize);
}

void ThumbnailManager::requestThumbnail(ThumbnailItem *item, const KFileItem &fileItem, const QSize &size)
{
    if (size.isEmpty()) {
        // ThumbnailItem will re-request with a valid size later
        return;
    }

    // Any previously queued request is superseded
    auto queueIt = std::ranges::find(m_thumbnailQueue, QPointer(item), &QueueEntry::item);
    if (queueIt != m_thumbnailQueue.end()) {
        m_thumbnailQueue.erase(queueIt);
    }

    // Check cache for thumbnail
    CacheKey cacheKey{fileItem, size};
    if (const QImage *cachedImage = m_thumbnailCache.object(cacheKey); cachedImage) {
        item->setThumbnail(*cachedImage, fileItem.url());
        return;
    }

    // Check if the thumbnail is already pending
    auto pendingIt = std::ranges::find(m_thumbnailJobs, cacheKey, &JobEntry::cacheKey);
    if (pendingIt != m_thumbnailJobs.end()) {
        if (!pendingIt->items.contains(item)) {
            pendingIt->items.append(item);
        }
        return;
    }

    m_thumbnailQueue.append({item, cacheKey});

    sortQueueLater();
    generateLater();
}

void ThumbnailManager::dropThumbnail(const QUrl &url)
{
    for (const CacheKey &key : m_thumbnailCache.keys()) {
        if (key.fileItem.url() == url) {
            m_thumbnailCache.remove(key);
        }
    }

    m_thumbnailQueue.removeIf([&url](const QueueEntry &entry) {
        return entry.cacheKey.fileItem.url() == url;
    });

    for (auto it = m_thumbnailJobs.begin(); it != m_thumbnailJobs.end();) {
        if (it->cacheKey.fileItem.url() == url) {
            it->previewJob->kill();
            it = m_thumbnailJobs.erase(it);
        } else {
            ++it;
        }
    }

    Q_EMIT droppedThumbnail(url);
}

void ThumbnailManager::dropThumbnails()
{
    m_thumbnailCache.clear();
    m_thumbnailQueue.clear();

    for (const auto &pending : m_thumbnailJobs) {
        pending.previewJob->kill();
    }
    m_thumbnailJobs.clear();

    Q_EMIT droppedThumbnails();
}

void ThumbnailManager::sortQueueLater()
{
    if (!m_sortQueued) {
        m_sortQueued = true;
        QMetaObject::invokeMethod(this, &ThumbnailManager::sortQueue, Qt::QueuedConnection);
    }
}

void ThumbnailManager::generateLater()
{
    if (!m_generateQueued) {
        m_generateQueued = true;
        QMetaObject::invokeMethod(this, &ThumbnailManager::generate, Qt::QueuedConnection);
    }
}

void ThumbnailManager::sortQueue()
{
    m_sortQueued = false;

    m_thumbnailQueue.removeIf([](const QueueEntry &entry) {
        return !entry.item;
    });

    std::ranges::sort(m_thumbnailQueue, [](const QueueEntry &a, const QueueEntry &b) {
        return a.item->priority() < b.item->priority();
    });
}

void ThumbnailManager::generate()
{
    m_generateQueued = false;

    if (m_thumbnailJobs.count() >= s_previewJobLimit || m_thumbnailQueue.isEmpty()) {
        return;
    }

    const QueueEntry entry = m_thumbnailQueue.takeFirst();
    if (!entry.item) {
        generateLater();
        return;
    }

    if (const QImage *cachedImage = m_thumbnailCache.object(entry.cacheKey); cachedImage) {
        entry.item->setThumbnail(*cachedImage, entry.cacheKey.fileItem.url());

        generateLater();
        return;
    }

    static const auto plugins = KIO::PreviewJob::availablePlugins();

    KIO::PreviewJob *previewJob = KIO::filePreview({entry.cacheKey.fileItem}, entry.cacheKey.thumbnailSize, &plugins);
    previewJob->setIgnoreMaximumSize(true);

    JobEntry jobEntry{{entry.item}, entry.cacheKey, previewJob};

    // Collect any queued requests for the same thumbnail by other items
    m_thumbnailQueue.removeIf([&](const QueueEntry &queueEntry) {
        if (queueEntry.cacheKey != jobEntry.cacheKey) {
            return false;
        }

        jobEntry.items << queueEntry.item;
        return true;
    });

    m_thumbnailJobs.append(jobEntry);

    connect(previewJob, &KIO::PreviewJob::generated, this, [this, previewJob](const KFileItem &, const QImage &preview) {
        finishJob(previewJob, preview);
    });

    connect(previewJob, &KIO::PreviewJob::failed, this, [this, previewJob](const KFileItem &) {
        finishJob(previewJob, std::nullopt);
    });

    generateLater();
}

void ThumbnailManager::finishJob(KIO::PreviewJob *job, std::optional<QImage> image)
{
    auto it = std::ranges::find(m_thumbnailJobs, job, &JobEntry::previewJob);
    if (it == m_thumbnailJobs.end()) {
        return;
    }

    const JobEntry jobEntry = *it;
    m_thumbnailJobs.erase(it);

    if (!image) {
        // Use file icon when preview generation fails
        image = QIcon::fromTheme(jobEntry.cacheKey.fileItem.iconName()).pixmap(jobEntry.cacheKey.thumbnailSize).toImage();
    }

    m_thumbnailCache.insert(jobEntry.cacheKey, new QImage(*image), image->sizeInBytes());

    for (const auto &item : jobEntry.items) {
        if (item) {
            item->setThumbnail(*image, jobEntry.cacheKey.fileItem.url());
        }
    }

    if (KOKO_THUMBNAILS_LOG().isDebugEnabled()) {
        qCDebug(KOKO_THUMBNAILS_LOG).nospace() << "Image cached with cost " << image->sizeInBytes() << "; " << image->size();

        const int cacheSize = m_thumbnailCache.size();
        const int totalCost = m_thumbnailCache.totalCost();
        const int maxCost = m_thumbnailCache.maxCost();

        const int percent =
            maxCost > 0 ? static_cast<int>((m_thumbnailCache.totalCost() * 100 + m_thumbnailCache.maxCost() / 2) / m_thumbnailCache.maxCost()) : 0;
        const int averageCost = cacheSize > 0 ? totalCost / cacheSize : 0;

        qCDebug(KOKO_THUMBNAILS_LOG).nospace() << "Thumbnail cache size " << cacheSize << ", cost " << totalCost << "/" << maxCost << " (" << percent
                                               << "%), average cost " << averageCost;
    }

    generateLater();
}

#include "moc_thumbnailmanager.cpp"
