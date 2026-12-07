QT += quick
CONFIG += c++17 release
TARGET = polyharmonicon
SOURCES += main.cpp
HEADERS += panel.h polyharmonicon_bridge.h
RESOURCES += qml.qrc
LIBS += -L$$(BRIDGE_DIR) -lpolyharmonicon_bridge
QMAKE_RPATHDIR += $$(BRIDGE_DIR)
