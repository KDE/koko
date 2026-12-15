// SPDX-FileCopyrightText: 2021 Carl Schwan <carl@carlschwan.eu>
// SPDX-License-Identifier: LGPL-2.1-or-later

#include <QDebug>
#include <QSignalSpy>
#include <QTest>

#include <QImage>
#include <QImageReader>
#include <QTemporaryFile>

#include "fileinfo.h"

class FileInfoTest : public QObject
{
    Q_OBJECT

private slots:
    void testSimple();
    void testCache();
    void testMultipageTiff();
};

void FileInfoTest::testSimple()
{
    QImage empty({1, 1}, QImage::Format_RGB32);
    empty.fill(QColor(0, 0, 0));
    QTemporaryFile file(QStringLiteral("XXXXXX.png"));
    if (file.open()) {
        empty.save(file.fileName(), "PNG");
        FileInfo fileInfo;
        QCOMPARE(fileInfo.status(), FileInfo::Status::Initial);
        fileInfo.setSource(QUrl::fromLocalFile(file.fileName()));
        QCOMPARE(fileInfo.status(), FileInfo::Status::Reading);

        QSignalSpy spy(&fileInfo, &FileInfo::infoChanged);
        spy.wait();

        QCOMPARE(fileInfo.status(), FileInfo::Status::Ready);
        QCOMPARE(fileInfo.mimeType(), QStringLiteral("image/png"));
        QCOMPARE(fileInfo.width(), 1);
        QCOMPARE(fileInfo.height(), 1);
    }
}

void FileInfoTest::testCache()
{
    QImage empty({1, 1}, QImage::Format_RGB32);
    empty.fill(QColor(0, 0, 0));
    QTemporaryFile file(QStringLiteral("XXXXXX.png"));
    QTemporaryFile file1(QStringLiteral("XXXXXX.png"));
    if (file.open() && file1.open()) {
        empty.save(file.fileName(), "PNG");
        empty.save(file1.fileName(), "PNG");

        FileInfo fileInfo;
        QCOMPARE(fileInfo.status(), FileInfo::Status::Initial);
        fileInfo.setSource(QUrl::fromLocalFile(file.fileName()));
        QCOMPARE(fileInfo.status(), FileInfo::Status::Reading);

        // request first image
        QSignalSpy spy(&fileInfo, &FileInfo::infoChanged);
        spy.wait();
        QCOMPARE(fileInfo.status(), FileInfo::Status::Ready);

        // request second image
        fileInfo.setSource(QUrl::fromLocalFile(file1.fileName()));
        QCOMPARE(fileInfo.status(), FileInfo::Status::Reading);
        spy.wait();
        QCOMPARE(fileInfo.status(), FileInfo::Status::Ready);

        // back original file
        fileInfo.setSource(QUrl::fromLocalFile(file.fileName()));
        // still ready because cached
        QCOMPARE(fileInfo.status(), FileInfo::Status::Ready);
    }
}

void FileInfoTest::testMultipageTiff()
{
    if (!QImageReader::supportedImageFormats().contains("tiff")) {
        QSKIP("The Qt TIFF plugin is unavailable.");
    }

    // Two grayscale pages with different sizes and pixel values.
    const auto data = QByteArray::fromBase64(
        "SUkqAAgAAAAJAAABBAABAAAAAgAAAAEBBAABAAAAAQAAAAIBAwABAAAACAAAAAMBAwABAAAAAQAAAAYBAwABAAAAAQAAABEBBAABAAAAegAAABYBBAABAAAAAQAA"
        "ABcBBAABAAAAAgAAABwBAwABAAAAAQAAAIgAAAAKCgAAAABJSSoACAAAAAkAAAEEAAEAAAABAAAAAQEEAAEAAAACAAAAAgEDAAEAAAAIAAAAAwEDAAEAAAABAAAA"
        "BgEDAAEAAAABAAAAEQEEAAEAAAD6AAAAFgEEAAEAAAACAAAAFwEEAAEAAAACAAAAHAEDAAEAAAABAAAAAAAAAPDwAAAAAA==");
    QTemporaryFile tiff(QStringLiteral("XXXXXX.tiff"));
    QVERIFY(tiff.open());
    QCOMPARE(tiff.write(data), data.size());
    tiff.close();

    FileInfo info;
    info.setSource(QUrl::fromLocalFile(tiff.fileName()));
    QTRY_COMPARE(info.status(), FileInfo::Ready);
    QCOMPARE(info.type(), FileInfo::RasterImageType);
    QCOMPARE(info.pageNavigationUnit(), FileInfo::DocumentPage);

    QImageReader reader(tiff.fileName());
    QCOMPARE(reader.imageCount(), 2);
    QVERIFY(!reader.jumpToImage(-1));
    QVERIFY(!reader.jumpToImage(2));
    QVERIFY(reader.jumpToImage(0));
    const auto firstPage = reader.read();
    QCOMPARE(firstPage.size(), QSize(2, 1));
    QVERIFY(reader.jumpToImage(1));
    const auto secondPage = reader.read();
    QCOMPARE(secondPage.size(), QSize(1, 2));
    QVERIFY(firstPage.pixelColor(0, 0) != secondPage.pixelColor(0, 0));
    QVERIFY(reader.jumpToImage(0));
    QCOMPARE(reader.read(), firstPage);

    QTemporaryFile png(QStringLiteral("XXXXXX.png"));
    QVERIFY(png.open());
    QVERIFY(firstPage.save(&png, "PNG"));
    png.close();
    info.setSource(QUrl::fromLocalFile(png.fileName()));
    QTRY_COMPARE(info.status(), FileInfo::Ready);
    QCOMPARE(info.pageNavigationUnit(), FileInfo::NoPageNavigation);

    info.setSource(QUrl::fromLocalFile(tiff.fileName()));
    QCOMPARE(info.status(), FileInfo::Ready);
    QCOMPARE(info.pageNavigationUnit(), FileInfo::DocumentPage);

    QTemporaryFile pending(QStringLiteral("XXXXXX.tiff"));
    QVERIFY(pending.open());
    QCOMPARE(pending.write(data), data.size());
    pending.close();
    const auto pendingUrl = QUrl::fromLocalFile(pending.fileName());
    info.setSource(pendingUrl);
    QCOMPARE(info.status(), FileInfo::Reading);
    info.setSource(QUrl::fromLocalFile(png.fileName()));

    FileInfo pendingInfo;
    pendingInfo.setSource(pendingUrl);
    QTRY_COMPARE(pendingInfo.status(), FileInfo::Ready);
    QCOMPARE(info.pageNavigationUnit(), FileInfo::NoPageNavigation);
}

QTEST_MAIN(FileInfoTest)

#include "fileinfotest.moc"
