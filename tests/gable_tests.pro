QT += core gui quick quickcontrols2 testlib dbus concurrent network
CONFIG += c++17 testcase
TARGET = gable_tests
TEMPLATE = app

INCLUDEPATH += ../src
DEFINES += GABLE_SRC=\\\"$$clean_path($$PWD/../src)\\\"

HEADERS += \
    ../src/backend.h \
    ../src/cli.h \
    ../src/elementlist.h \
    ../src/filepicker.h \
    ../src/ifcinfo.h \
    ../src/loader.h \
    ../src/mesh.h \
    ../src/portalfilepicker.h \
    ../src/step.h \
    ../src/theme.h \
    ../src/translator.h

SOURCES += \
    gable_tests.cpp \
    ../src/backend.cpp \
    ../src/cli.cpp \
    ../src/elementlist.cpp \
    ../src/ifcinfo.cpp \
    ../src/loader.cpp \
    ../src/mesh.cpp \
    ../src/portalfilepicker.cpp \
    ../src/step.cpp \
    ../src/theme.cpp \
    ../src/translator.cpp

RESOURCES += ../src/resources.qrc
