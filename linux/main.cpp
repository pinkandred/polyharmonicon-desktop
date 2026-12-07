#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include <QTimer>
#include <QImage>
#include <functional>
#include <QMouseEvent>
#include <QKeyEvent>
#include <QHash>
#include <QQuickItem>
#include <QFile>
#include <QJsonArray>
#ifdef Q_OS_MACOS
#include <QFontDatabase>
#include <QDir>
#endif
#include "panel.h"

int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
#ifdef Q_OS_MACOS
    // macOS does not ship the Linux faceplate fonts. Load those same families locally
    // for this app, preserving Theme.qml and without installing any system fonts.
    const QDir fonts(QCoreApplication::applicationDirPath() + "/../Resources/fonts");
    for (const QString &file : fonts.entryList({"*.otf", "*.ttf"}, QDir::Files)) {
        if (QFontDatabase::addApplicationFont(fonts.filePath(file)) < 0)
            qWarning("Could not load desktop font: %s", qPrintable(file));
    }
#endif
    app.setApplicationName("Polyharmonicon");
    app.setDesktopFileName("polyharmonicon");
    Panel panel;
    QQmlApplicationEngine qml;
    qml.rootContext()->setContextProperty("panel", &panel);
    QObject::connect(&qml, &QQmlApplicationEngine::objectCreationFailed, &app, [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    // POLYHARMONICON_UI=classic launches the original iPad-shaped faceplate (kept for the engine-wiring tests).
    qml.load(QUrl(qEnvironmentVariable("POLYHARMONICON_UI") == "classic" ? "qrc:/classic/Main.qml" : "qrc:/ui/Main.qml"));
    // POLYHARMONICON_SIZE=WxH resizes the window at start (screenshots, responsiveness tests).
    if (qEnvironmentVariableIsSet("POLYHARMONICON_SIZE")) {
        const QStringList wh = qEnvironmentVariable("POLYHARMONICON_SIZE").split('x');
        if (auto *w = qobject_cast<QQuickWindow *>(qml.rootObjects().value(0)); w && wh.size() == 2) w->resize(wh[0].toInt(), wh[1].toInt());
    }
    if (qEnvironmentVariableIsSet("POLYHARMONICON_PLAY")) { panel.call("demo"); panel.call("play"); }
    // Verification aid: POLYHARMONICON_SCREENSHOT=/path.png saves the window after 1.5 s and exits.
    const QByteArray shot = qgetenv("POLYHARMONICON_SCREENSHOT");
    if (!shot.isEmpty()) {
        QTimer::singleShot(1500, &app, [&] {
            auto *w = qobject_cast<QQuickWindow *>(qml.rootObjects().value(0));
            if (w) w->grabWindow().save(QString::fromLocal8Bit(shot));
            QCoreApplication::quit();
        });
    }
    // Verification aid: POLYHARMONICON_SCRIPT="action[args];wait=ms;shot=/path.png;..." drives the panel
    // exactly like a person would (same actions the QML sends), e.g. "modeDown[\"SOUND\"];wait=200;shot=/tmp/a.png;quit".
    const QString script = qEnvironmentVariable("POLYHARMONICON_SCRIPT");
    if (!script.isEmpty()) {
        auto *steps = new QStringList(script.split(';', Qt::SkipEmptyParts));
        auto *run = new std::function<void()>();
        *run = [&, steps, run]() {
            while (!steps->isEmpty()) {
                QString st = steps->takeFirst().trimmed();
                if (qEnvironmentVariableIsSet("POLYHARMONICON_DEBUG")) fprintf(stderr, "script: %s\n", qPrintable(st));
                if (st.startsWith("wait=")) { QTimer::singleShot(st.mid(5).toInt(), &app, *run); return; }
                if (st.startsWith("shot=")) {
                    auto *w = qobject_cast<QQuickWindow *>(qml.rootObjects().value(0));
                    if (w) w->grabWindow().save(st.mid(5));
                    continue;
                }
                if (st == "quit") { QCoreApplication::quit(); return; }
                // Synthetic pointer input: press=x,y  move=x,y  release=x,y  dblclick=x,y  (window coordinates), or
                // press=@objectName:fx,fy[:shift+ctrl+alt]  — fx,fy are fractions of that item's size (robust to layout).
                if (st.startsWith("press=") || st.startsWith("move=") || st.startsWith("release=") || st.startsWith("dblclick=") || st.startsWith("rclick=")) {
                    auto *w = qobject_cast<QQuickWindow *>(qml.rootObjects().value(0));
                    const QString kind = st.left(st.indexOf('='));
                    QString spec = st.mid(st.indexOf('=') + 1);
                    Qt::KeyboardModifiers mods = Qt::NoModifier;
                    QPointF p(-1, -1);
                    if (spec.startsWith('@')) {
                        const QStringList parts = spec.mid(1).split(':');
                        const QStringList f = parts.value(1).split(',');
                        QQuickItem *hit = nullptr;
                        std::function<void(QQuickItem *)> walk = [&](QQuickItem *it) {
                            if (it->objectName() == parts.value(0) && it->isVisible()) hit = it;
                            for (auto *c : it->childItems()) walk(c);
                        };
                        if (w) walk(w->contentItem());
                        if (!hit) { fprintf(stderr, "pointer: no visible item %s\n", qPrintable(parts.value(0))); continue; }
                        p = hit->mapToScene(QPointF(f.value(0).toDouble() * hit->width(), f.value(1).toDouble() * hit->height()));
                        for (const QString &m : parts.value(2).split('+')) {
                            if (m == "shift") mods |= Qt::ShiftModifier; else if (m == "ctrl") mods |= Qt::ControlModifier; else if (m == "alt") mods |= Qt::AltModifier;
                        }
                    } else {
                        const QStringList xy = spec.split(',');
                        if (xy.size() == 2) p = QPointF(xy[0].toDouble(), xy[1].toDouble());
                    }
                    if (w && p.x() >= 0) {
                        static Qt::MouseButtons down = Qt::NoButton;
                        static Qt::MouseButton downBtn = Qt::LeftButton;
                        auto ev = [&](QEvent::Type ty, Qt::MouseButton b, Qt::MouseButtons bs) {
                            QMouseEvent e(ty, p, w->mapToGlobal(p), b, bs, mods); QGuiApplication::sendEvent(w, &e); };
                        if (kind == "press") { down = Qt::LeftButton; downBtn = Qt::LeftButton; ev(QEvent::MouseButtonPress, Qt::LeftButton, down); }
                        else if (kind == "move") ev(QEvent::MouseMove, Qt::NoButton, down);
                        else if (kind == "release") { ev(QEvent::MouseButtonRelease, downBtn, Qt::NoButton); down = Qt::NoButton; }
                        else if (kind == "rclick") { ev(QEvent::MouseButtonPress, Qt::RightButton, Qt::RightButton); ev(QEvent::MouseButtonRelease, Qt::RightButton, Qt::NoButton); }
                        else if (kind == "dblclick") {
                            ev(QEvent::MouseButtonPress, Qt::LeftButton, Qt::LeftButton); ev(QEvent::MouseButtonRelease, Qt::LeftButton, Qt::NoButton);
                            ev(QEvent::MouseButtonDblClick, Qt::LeftButton, Qt::LeftButton); ev(QEvent::MouseButtonRelease, Qt::LeftButton, Qt::NoButton);
                        }
                    }
                    continue;
                }
                if (st.startsWith("key=") || st.startsWith("keyup=")) {   // key=Space | key=alt+Left | key=A   (press) / keyup=... (release)
                    auto *w = qobject_cast<QQuickWindow *>(qml.rootObjects().value(0));
                    QStringList parts = st.mid(st.indexOf('=') + 1).split('+');
                    const QString n = parts.takeLast();
                    Qt::KeyboardModifiers mods = Qt::NoModifier;
                    for (const QString &m : parts) { if (m == "shift") mods |= Qt::ShiftModifier; else if (m == "ctrl") mods |= Qt::ControlModifier; else if (m == "alt") mods |= Qt::AltModifier; }
                    static const QHash<QString, int> names = { {"Space", Qt::Key_Space}, {"Shift", Qt::Key_Shift}, {"F1", Qt::Key_F1}, {"F2", Qt::Key_F2}, {"F3", Qt::Key_F3},
                        {"F4", Qt::Key_F4}, {"F5", Qt::Key_F5}, {"F6", Qt::Key_F6}, {"F7", Qt::Key_F7}, {"F8", Qt::Key_F8}, {"Comma", Qt::Key_Comma}, {"Delete", Qt::Key_Delete},
                        {"Backspace", Qt::Key_Backspace}, {"PageUp", Qt::Key_PageUp}, {"PageDown", Qt::Key_PageDown}, {"Left", Qt::Key_Left}, {"Right", Qt::Key_Right}, {"Up", Qt::Key_Up}, {"Down", Qt::Key_Down}, {"Escape", Qt::Key_Escape} };
                    int k = names.value(n, n.size() == 1 ? n[0].toUpper().unicode() : 0);
                    if (w && k) {
                        QKeyEvent ev(st.startsWith("keyup=") ? QEvent::KeyRelease : QEvent::KeyPress, k, mods);
                        QGuiApplication::sendEvent(w, &ev);
                    }
                    continue;
                }
                if (st.startsWith("clicktext=")) {    // clicktext=LABEL : click the centre of the visible Text item containing LABEL
                    auto *w = qobject_cast<QQuickWindow *>(qml.rootObjects().value(0));
                    const QString want = st.mid(10);
                    QQuickItem *hit = nullptr;
                    std::function<void(QQuickItem *)> walk = [&](QQuickItem *it) {
                        const QVariant t = it->property("text");
                        if (t.isValid() && t.toString().contains(want) && it->isVisible() && it->width() > 0 && it->height() > 0) hit = it;
                        for (auto *c : it->childItems()) walk(c);
                    };
                    if (w) walk(w->contentItem());
                    if (hit) {
                        QPointF p = hit->mapToScene(QPointF(hit->width() / 2, hit->height() / 2));
                        if (qEnvironmentVariableIsSet("POLYHARMONICON_DEBUG")) fprintf(stderr, "clicktext '%s' -> %s at %.0f,%.0f\n", qPrintable(want), hit->metaObject()->className(), p.x(), p.y());
                        QMouseEvent a(QEvent::MouseButtonPress, p, w->mapToGlobal(p), Qt::LeftButton, Qt::LeftButton, Qt::NoModifier);
                        QMouseEvent b(QEvent::MouseButtonRelease, p, w->mapToGlobal(p), Qt::LeftButton, Qt::NoButton, Qt::NoModifier);
                        QGuiApplication::sendEvent(w, &a); QGuiApplication::sendEvent(w, &b);
                    } else fprintf(stderr, "clicktext: no visible item %s\n", qPrintable(want));
                    continue;
                }
                if (st.startsWith("ui=")) {          // ui=SEQ : switch the desktop workspace mode (mode key equivalent)
                    if (auto *w = qml.rootObjects().value(0)) w->setProperty("uiMode", st.mid(3));
                    continue;
                }
                if (st.startsWith("dump=")) {      // dump=path : write the current state JSON
                    // The state snapshot plus what only the faceplate knows: the workspace mode, the window size, and the scene
                    // geometry of every named item (so tests can assert layout and hit-test by name).
                    QVariantMap m = panel.state();
                    if (auto *root = qml.rootObjects().value(0)) {
                        m["_ui"] = root->property("uiMode");
                        if (auto *w = qobject_cast<QQuickWindow *>(root)) {
                            m["_win"] = QVariantList{w->width(), w->height()};
                            QVariantMap items;
                            std::function<void(QQuickItem *)> walk = [&](QQuickItem *it) {
                                if (!it->objectName().isEmpty()) {
                                    const QPointF p = it->mapToScene(QPointF(0, 0));
                                    items[it->objectName()] = QVariantList{p.x(), p.y(), it->width(), it->height(), it->isVisible()};
                                }
                                for (auto *c : it->childItems()) walk(c);
                            };
                            walk(w->contentItem());
                            m["_items"] = items;
                        }
                        m["_meters"] = panel.meters();
                    }
                    QFile f(st.mid(5)); if (f.open(QIODevice::WriteOnly)) f.write(QJsonDocument::fromVariant(m).toJson());
                    continue;
                }
                int b = st.indexOf('[');
                QString name = b < 0 ? st : st.left(b);
                QVariantList args;
                if (b >= 0) args = QJsonDocument::fromJson(st.mid(b).toUtf8()).array().toVariantList();
                panel.call(name, args);
            }
        };
        QTimer::singleShot(800, &app, *run);
    }
    return app.exec();
}
