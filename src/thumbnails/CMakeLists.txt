# SPDX-FileCopyrightText: 2025 Oliver Beard <olib141@outlook.com>
# SPDX-License-Identifier: BSD-2-Clause

qt_add_library(photos_thumbnails_static STATIC
    thumbnailitem.cpp
    thumbnailitem.h
    thumbnailmanager.cpp
    thumbnailmanager.h
)

ecm_qt_declare_logging_category(photos_thumbnails_static
    HEADER koko_thumbnails_logging.h
    IDENTIFIER KOKO_THUMBNAILS_LOG
    CATEGORY_NAME org.kde.koko.thumbnails
    EXPORT KOKO
    DESCRIPTION "Koko (thumbnails)"
)

target_link_libraries(photos_thumbnails_static PUBLIC
    Qt::Quick
    KF6::KIOGui
    photos_settings_static
)

ecm_add_qml_module(photos_thumbnails_static
    URI "org.kde.photos.thumbnails"
    GENERATE_PLUGIN_SOURCE
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/src/org/kde/photos/thumbnails
)
