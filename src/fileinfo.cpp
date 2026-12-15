/*
 * SPDX-FileCopyrightText: 2021 Arjen Hiemstra <ahiemstra@heimr.nl>
 *
 * SPDX-License-Identifier: LGPL-2.0-or-later
 */

#include "fileinfo.h"

#include <optional>

#include <QDebug>
#include <QDir>
#include <QFileInfo>
#include <QGlobalStatic>
#include <QImageReader>
#include <QMetaObject>
#include <QMimeDatabase>
#include <QPointer>
#include <QRunnable>
#include <QSet>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QThreadPool>

#include <KFileItem>
#include <KIO/FileCopyJob>
#include <KIO/StatJob>
#include <KProtocolInfo>
#include <KProtocolManager>

struct FileInfoCacheEntry {
    QUrl source;
    QUrl localSource;
    bool writable = false;
    QString mimeType;
    FileInfo::Type type = FileInfo::UnknownType;
    FileInfo::PageNavigationUnit pageNavigationUnit = FileInfo::NoPageNavigation;
    int width = -1;
    int height = -1;
};

/**
 * To make FileInfo objects cheap to use from QML, we cache the information it
 * uses in a separate structure. This allows FileInfo to quickly lookup and
 * retrieve information if we have already analyzed a file before. If not, we
 * use a background job to retrieve the actual information so we do not block
 * any other thread with potentially expensive file operations.
 */
class FileInfoCache : public QObject
{
    Q_OBJECT
public:
    FileInfoCache();

    std::shared_ptr<FileInfoCacheEntry> get(const QUrl &url);

    void read(const QUrl &url);
    void download(const QUrl &url, bool writable);
    void startReading(const QUrl &url, const QUrl &localUrl, bool writable);
    void readingFinished(const QUrl &url, std::shared_ptr<FileInfoCacheEntry> entry);
    void upload(const QUrl &url, FileInfo *requester);
    void startUpload(const QUrl &url, const QUrl &localUrl);
    void uploadFinished(const QUrl &url, bool success, const QString &backupPath);

    Q_SIGNAL void cacheUpdated(const QUrl &url);

    QThreadPool threadPool;
    QHash<QUrl, std::shared_ptr<FileInfoCacheEntry>> cache;
    QSet<QUrl> pending;
    QSet<QUrl> uploading;
    QSet<QUrl> queuedUploads;
    QHash<QUrl, QString> failedUploads;
    QMultiHash<QUrl, QPointer<FileInfo>> uploadRequesters;
    QTemporaryDir downloadDir;
};

Q_GLOBAL_STATIC(FileInfoCache, cache);

class FileInfoRunnable : public QRunnable
{
public:
    QUrl source;
    QUrl localSource;
    bool writable = false;

    void run() override
    {
        auto entry = std::make_shared<FileInfoCacheEntry>();
        entry->source = source;
        entry->localSource = localSource;
        entry->writable = writable;

        QMimeDatabase db;
        auto mimeType = db.mimeTypeForFile(localSource.toLocalFile(), QMimeDatabase::MatchContent);

        if (!mimeType.isValid()) {
            // Mime type is not valid, so either the source does not exist or we
            // don't have permission to read it. In any case, we cannot retrieve
            // information for this file, so abort.

            // Make a local copy of the source variable so we don't need to
            // capture "this" which will be destroyed after it completes.
            auto s = source;

            QMetaObject::invokeMethod(
                cache(),
                [s]() {
                    cache()->readingFinished(s, nullptr);
                },
                Qt::QueuedConnection);
            return;
        }

        auto mimeTypeName = mimeType.name();
        entry->mimeType = mimeTypeName;

        if (mimeTypeName.startsWith(QStringLiteral("video/")) || //
            mimeTypeName == QStringLiteral("application/x-matroska")) {
            entry->type = FileInfo::VideoType;
        } else if (mimeTypeName.startsWith(QStringLiteral("image/svg"))) {
            entry->type = FileInfo::VectorImageType;
        } else if (mimeTypeName.startsWith(QStringLiteral("image/"))) {
            entry->type = FileInfo::RasterImageType;
        }

        if (entry->type != FileInfo::VideoType) {
            QImageReader reader(localSource.toLocalFile());
            reader.setAutoTransform(true);

            if (entry->type == FileInfo::UnknownType && (mimeType.isDefault() || mimeTypeName == QStringLiteral("application/x-iff"))) {
                // An IFF collection may lack the magic of a single ILBM image.
                reader.setDecideFormatFromContent(true);
                if (reader.format() == "iff") {
                    entry->type = FileInfo::RasterImageType;
                    entry->mimeType = QStringLiteral("image/x-ilbm");
                }
            }

            if (entry->type == FileInfo::RasterImageType) {
                if (reader.supportsAnimation()) {
                    entry->type = FileInfo::AnimatedImageType;
                } else {
                    // Other formats can expose icon sizes or mip levels as frames.
                    const auto format = reader.format();
                    if (format == "tiff" || format == "tif") {
                        entry->pageNavigationUnit = FileInfo::DocumentPage;
                    } else if (format == "iff" || format == "ilbm" || format == "lbm") {
                        entry->pageNavigationUnit = FileInfo::StaticImage;
                    } else if (format == "exr") {
                        entry->pageNavigationUnit = FileInfo::ImageView;
                    }
                }
            }

            auto size = reader.size();
            if (size.isValid()) {
                // QImageReader::size() does not respect auto transform, and
                // reads directly from image headers, meaning we have to apply
                // any advertised transformation ourselves

                if (reader.transformation().testFlag(QImageIOHandler::TransformationRotate90)) {
                    // Rotations by 90 or 270 degrees swap dimensions; other
                    // relevant values include the TransformationRotate90 bit,
                    // so we only need to handle it
                    size.transpose();
                }

                entry->width = size.width();
                entry->height = size.height();
            } else {
                // If we can't get size from metadata, read into a QImage for it
                auto image = reader.read();
                entry->width = image.width();
                entry->height = image.height();
            }
        }

        QMetaObject::invokeMethod(
            cache(),
            [entry]() {
                cache()->readingFinished(entry->source, entry);
            },
            Qt::QueuedConnection);
    }
};

FileInfoCache::FileInfoCache()
    : QObject(nullptr)
{
    // Since the runnable is mostly IO bound, there is not really any reason to
    // execute more than one of it in parallel.
    threadPool.setMaxThreadCount(1);
}

std::shared_ptr<FileInfoCacheEntry> FileInfoCache::get(const QUrl &url)
{
    if (!url.isValid()) {
        return nullptr;
    }

    if (cache.contains(url)) {
        return cache.value(url);
    }

    return nullptr;
}

void FileInfoCache::read(const QUrl &url)
{
    if (pending.contains(url)) {
        return;
    }
    pending.insert(url);

    if (url.isLocalFile()) {
        startReading(url, url, KProtocolManager::supportsWriting(url) && KFileItem(url).isWritable());
        return;
    }

    auto job = KIO::stat(url, KIO::HideProgressInfo);
    connect(job, &KJob::result, this, [this, url, job]() {
        const bool writable = !job->error() && KProtocolManager::supportsWriting(url) && KFileItem(job->statResult(), url).isWritable();
        const QUrl localUrl = !job->error() && KProtocolInfo::protocolClass(url.scheme()) == QLatin1String(":local") ? job->mostLocalUrl() : QUrl();
        if (localUrl.isLocalFile()) {
            startReading(url, localUrl, writable);
        } else {
            download(url, writable);
        }
    });
}

void FileInfoCache::download(const QUrl &url, bool writable)
{
    if (!downloadDir.isValid()) {
        qWarning() << "Could not create a temporary directory to download" << url;
        readingFinished(url, nullptr);
        return;
    }

    QTemporaryDir dir(downloadDir.filePath(QStringLiteral("XXXXXX")));
    dir.setAutoRemove(false);
    if (!dir.isValid()) {
        qWarning() << "Could not create a temporary directory to download" << url;
        readingFinished(url, nullptr);
        return;
    }
    const QUrl localUrl = QUrl::fromLocalFile(dir.filePath(url.fileName()));

    auto job = KIO::file_copy(url, localUrl, -1, KIO::Overwrite | KIO::HideProgressInfo);
    connect(job, &KJob::result, this, [this, url, localUrl, writable, job, dir = std::move(dir)]() mutable {
        if (job->error()) {
            qWarning() << "Could not download" << url << ":" << job->errorString();
            dir.remove();
            readingFinished(url, nullptr);
            return;
        }

        startReading(url, localUrl, writable);
    });
}

void FileInfoCache::startReading(const QUrl &url, const QUrl &localUrl, bool writable)
{
    auto runnable = new FileInfoRunnable;
    runnable->source = url;
    runnable->localSource = localUrl;
    runnable->writable = writable;
    threadPool.start(runnable);
}

void FileInfoCache::readingFinished(const QUrl &source, std::shared_ptr<FileInfoCacheEntry> entry)
{
    pending.remove(source);
    if (entry) {
        cache.insert(source, entry);
    }
    Q_EMIT cacheUpdated(source);
}

void FileInfoCache::upload(const QUrl &url, FileInfo *requester)
{
    const auto entry = cache.value(url);
    if (!entry || !entry->localSource.toLocalFile().startsWith(downloadDir.path() + QLatin1Char('/'))) {
        return;
    }

    if (!uploadRequesters.contains(url, requester)) {
        uploadRequesters.insert(url, requester);
    }

    if (uploading.contains(url)) {
        queuedUploads.insert(url);
        return;
    }

    startUpload(url, entry->localSource);
}

void FileInfoCache::startUpload(const QUrl &url, const QUrl &localUrl)
{
    const QString backupRoot = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation) + QStringLiteral("/unsaved-edits");
    QDir().mkpath(backupRoot);

    QTemporaryDir backupDir(backupRoot + QStringLiteral("/XXXXXX"));
    backupDir.setAutoRemove(false);
    const QString backupPath = backupDir.filePath(url.fileName());
    if (!backupDir.isValid() || !QFile::copy(localUrl.toLocalFile(), backupPath)) {
        qWarning() << "Could not back up" << localUrl << "before uploading it to" << url;
        if (backupDir.isValid()) {
            backupDir.remove();
        }
        uploadFinished(url, false, failedUploads.value(url));
        return;
    }

    if (failedUploads.contains(url)) {
        QFileInfo(failedUploads.take(url)).dir().removeRecursively();
    }

    uploading.insert(url);

    auto job = KIO::file_copy(QUrl::fromLocalFile(backupPath), url, -1, KIO::Overwrite | KIO::HideProgressInfo);
    connect(job, &KJob::result, this, [this, url, localUrl, backupPath, job]() {
        uploading.remove(url);

        if (job->error()) {
            qWarning() << "Could not upload" << url << ":" << job->errorString() << "- the edited file was kept at" << backupPath;
            failedUploads.insert(url, backupPath);
        } else {
            QFileInfo(backupPath).dir().removeRecursively();
        }

        if (queuedUploads.remove(url)) {
            startUpload(url, localUrl);
            return;
        }

        uploadFinished(url, !job->error(), job->error() ? backupPath : QString());
    });
}

void FileInfoCache::uploadFinished(const QUrl &url, bool success, const QString &backupPath)
{
    const auto requesters = uploadRequesters.values(url);
    uploadRequesters.remove(url);

    for (const auto &requester : requesters) {
        if (!requester) {
            continue;
        }

        if (success) {
            Q_EMIT requester->uploaded(url);
        } else {
            Q_EMIT requester->uploadFailed(url, backupPath);
        }
    }
}

FileInfo::FileInfo(QObject *parent)
    : QObject(parent)
{
    connect(cache(), &FileInfoCache::cacheUpdated, this, &FileInfo::onCacheUpdated);
}

FileInfo::~FileInfo() = default;

QUrl FileInfo::source() const
{
    return m_source;
}

void FileInfo::setSource(const QUrl &source)
{
    if (m_source == source) {
        return;
    }

    m_source = source;
    Q_EMIT sourceChanged();
    Q_EMIT localSourceChanged();

    auto result = cache()->get(source);
    if (!result) {
        setStatus(Reading);
        cache()->read(source);
        return;
    }

    m_info = result;
    setStatus(Ready);

    Q_EMIT infoChanged();
    Q_EMIT localSourceChanged();
}

QUrl FileInfo::localSource() const
{
    if (m_source.isLocalFile()) {
        return m_source;
    }

    if (!m_info || m_info->source != m_source) {
        return QUrl{};
    }

    return m_info->localSource;
}

bool FileInfo::isWritable() const
{
    return m_info && m_info->source == m_source && m_info->writable;
}

void FileInfo::upload(const QUrl &url)
{
    cache()->upload(url, this);
}

FileInfo::Status FileInfo::status() const
{
    return m_status;
}

QString FileInfo::mimeType() const
{
    if (!m_info) {
        return QString{};
    }

    return m_info->mimeType;
}

FileInfo::Type FileInfo::type() const
{
    if (!m_info) {
        return UnknownType;
    }

    return m_info->type;
}

FileInfo::PageNavigationUnit FileInfo::pageNavigationUnit() const
{
    return m_info ? m_info->pageNavigationUnit : NoPageNavigation;
}

int FileInfo::width() const
{
    if (!m_info) {
        return -1;
    }

    return m_info->width;
}

int FileInfo::height() const
{
    if (!m_info) {
        return -1;
    }

    return m_info->height;
}

void FileInfo::setStatus(FileInfo::Status newStatus)
{
    if (newStatus == m_status) {
        return;
    }

    m_status = newStatus;
    Q_EMIT statusChanged();
}

void FileInfo::onCacheUpdated(const QUrl &source)
{
    if (source != m_source) {
        return;
    }

    auto result = cache->get(source);
    if (result) {
        m_info = result;
        Q_EMIT infoChanged();
        Q_EMIT localSourceChanged();

        setStatus(Ready);
    } else {
        setStatus(Error);
    }
}

#include "fileinfo.moc"
