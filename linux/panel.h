#pragma once
#include <QObject>
#include <QTimer>
#include <QJsonDocument>
#include <QJsonObject>
#include <QVariantMap>
#include <QVariantList>
#include <QJsonArray>
#include "polyharmonicon_bridge.h"

// Thin bridge between QML and the Swift instrument. QML owns no musical state: it renders the
// JSON snapshot the instrument publishes and sends gestures back as named actions.
class Panel : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap state READ state NOTIFY stateChanged)
    Q_PROPERTY(bool audioOk READ audioOk NOTIFY audioChanged)
    Q_PROPERTY(QVariantList meters READ meters NOTIFY metersChanged)
public:
    explicit Panel(QObject *p = nullptr) : QObject(p) {
        ph_init();
        connect(&m_timer, &QTimer::timeout, this, &Panel::tick);
        m_timer.start(4);
        refresh();
    }
    ~Panel() override { ph_shutdown(); }

    QVariantMap state() const { return m_state; }
    bool audioOk() const { return m_audio; }
    QVariantList meters() const { return m_meters; }

    Q_INVOKABLE void call(const QString &name, const QVariantList &args = QVariantList()) {
        const QByteArray n = name.toUtf8();
        const QByteArray a = QJsonDocument(QJsonArray::fromVariantList(args)).toJson(QJsonDocument::Compact);
        char *r = ph_call(n.constData(), a.constData());
#ifdef Q_OS_MACOS
        if (r && name == "stripTouch") {
            const QJsonObject reply = QJsonDocument::fromJson(QByteArray(r)).object()["v"].toObject();
            if (reply.contains("strumDegree")) emit strumNote(reply["strumDegree"].toInt());
        }
#endif
        ph_free(r);
        m_dirty = true;
    }

signals:
#ifdef Q_OS_MACOS
    void strumNote(int degree);
#endif
    void stateChanged();
    void audioChanged();
    void metersChanged();

private:
    void tick() {
        ph_pump();
        long long rev = ph_revision();
        m_frame++;
        // ~60 Hz refresh, only when something changed.
        if ((rev != m_rev || m_dirty) && m_frame % 4 == 0) { m_rev = rev; m_dirty = false; refresh(); }
        if (m_frame % 6 == 0) {                       // ~25 Hz level meters on their own channel (no full snapshot)
            if (char *m = ph_meters()) {
                const QVariantList l = QJsonDocument::fromJson(QByteArray(m)).array().toVariantList();
                ph_free(m);
                if (l != m_meters) { m_meters = l; emit metersChanged(); }
            }
        }
        bool ok = ph_audio_streaming();
        if (ok != m_audio) { m_audio = ok; emit audioChanged(); }
    }
    void refresh() {
        char *s = ph_state();
        if (!s) return;
        m_state = QJsonDocument::fromJson(QByteArray(s)).object().toVariantMap();
        ph_free(s);
        emit stateChanged();
    }
    QTimer m_timer; QVariantList m_meters; QVariantMap m_state; long long m_rev = -1; bool m_dirty = true; bool m_audio = false; int m_frame = 0;
};
