# Reuse the exact desktop faceplate and C bridge, with a separate platform build directory.
include(../linux/polyharmonicon.pro)
SOURCES = $$PWD/../linux/main.cpp
HEADERS = $$PWD/../linux/panel.h $$PWD/../linux/polyharmonicon_bridge.h
RESOURCES = $$PWD/build/mac-qml.qrc
INCLUDEPATH += $$PWD/../linux
TARGET = PolyharmoniconDesktop
QMAKE_MACOSX_DEPLOYMENT_TARGET = 14.0
# qmake already adds the bundle Frameworks rpath. Drop the Linux .pro's build-tree
# rpath so the launched instrument always uses the bridge copied into this app.
QMAKE_RPATHDIR =
# Qt 6.8's ARM yield intrinsic needs its declaration with the Xcode 26 SDK.
contains(QT_ARCH, arm64): QMAKE_CXXFLAGS += -include arm_acle.h
QMAKE_TARGET_BUNDLE_PREFIX = org.pinkandred
# Xcode 26 removed AGL, which Homebrew Qt 6.8 lists in its transitive .prl metadata.
# All Qt module dependencies are already provided by QT += quick; use their dynamic frameworks.
CONFIG -= link_prl
QMAKE_LIBS_OPENGL = -framework OpenGL
