#include "loader.h"

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QStandardPaths>
#include <QThread>
#include <QtConcurrent>

Loader::Loader(const QString &cacheDirectory, QObject *parent)
    : QObject(parent),
      m_cacheDirectory(!cacheDirectory.isEmpty() ? cacheDirectory
                       : QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation) + "/gable/models") {}

Loader::~Loader() {
    cancel();
}

QString Loader::findIfcConvert() {
    const QString fromEnvironment = qEnvironmentVariable("GABLE_IFCCONVERT");
    if (!fromEnvironment.isEmpty())
        return QFileInfo(fromEnvironment).isExecutable() ? fromEnvironment : QString();
    const QString here = QCoreApplication::applicationDirPath();
    for (const QString &candidate : {here + "/../lib/gable/ifcconvert/IfcConvert",
                                     here + "/../vendor/ifcconvert/IfcConvert",
                                     here + "/../../vendor/ifcconvert/IfcConvert",
                                     QStringLiteral("/usr/lib/gable/ifcconvert/IfcConvert")}) {
        if (QFileInfo(candidate).isExecutable())
            return QFileInfo(candidate).canonicalFilePath();
    }
    for (const QString &name : {QStringLiteral("IfcConvert"), QStringLiteral("ifcconvert")}) {
        const QString found = QStandardPaths::findExecutable(name);
        if (!found.isEmpty())
            return found;
    }
    return QString();
}

QStringList Loader::convertArguments(const QString &input, const QString &output) {
    // Groups named by GlobalId tie each mesh back to its IFC element, and
    // world coordinates put every element where the building has it.
    // Openings, spaces, and spatial zones are volumes rather than things, and
    // drawn they would wrap the building in boxes that catch every click.
    return {QStringLiteral("--use-element-guids"),
            QStringLiteral("--use-world-coords"),
            QStringLiteral("-j"), QString::number(qMax(1, QThread::idealThreadCount())),
            QStringLiteral("-y"),
            QStringLiteral("--exclude"), QStringLiteral("entities"),
            QStringLiteral("IfcOpeningElement"), QStringLiteral("IfcSpace"), QStringLiteral("IfcSpatialZone"),
            QStringLiteral("--"),
            input, output};
}

double Loader::parseProgress(const QByteArray &output) {
    const qsizetype open = output.lastIndexOf('[');
    if (open < 0)
        return -1;
    qsizetype close = output.indexOf(']', open);
    const QByteArray bar = output.mid(open + 1, close < 0 ? -1 : close - open - 1);
    if (bar.isEmpty() || bar.count('#') + bar.count(' ') != bar.size())
        return -1;
    // A bar is 50 wide; a partial redraw still counts its marks out of 50.
    return qBound(0.0, double(bar.count('#')) / 50.0, 1.0);
}

QByteArray Loader::contentHash(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    QCryptographicHash hash(QCryptographicHash::Sha1);
    if (!hash.addData(&file))
        return {};
    return hash.result().toHex();
}

QString Loader::cacheKey(const QString &path, const QString &ifcConvert, const QByteArray &contentHash) const {
    // A different file, a changed file, or a different IfcConvert each make
    // a new entry. Size and time alone miss a rewrite that lands in the same
    // second with the same length, so the file's own bytes are in the key.
    // The arguments' version keeps old entries from being used after a change
    // to how models are converted.
    const QFileInfo model(path), tool(ifcConvert);
    QCryptographicHash hash(QCryptographicHash::Sha1);
    hash.addData(QByteArrayLiteral("gable-obj-2\n"));
    hash.addData(model.absoluteFilePath().toUtf8());
    hash.addData(contentHash);
    hash.addData(tool.canonicalFilePath().toUtf8());
    hash.addData(QByteArray::number(tool.lastModified().toMSecsSinceEpoch()));
    hash.addData(convertArguments(QString(), QString()).join(' ').toUtf8());
    return QString::fromLatin1(hash.result().toHex());
}

void Loader::setProgress(double progress) {
    if (qFuzzyCompare(progress + 1, m_progress + 1))
        return;
    m_progress = progress;
    emit progressChanged();
}

void Loader::pruneCache() {
    // Newest first by when each model was last opened, which touches its OBJ.
    QFileInfoList entries;
    for (const QFileInfo &entry : QDir(m_cacheDirectory).entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot))
        entries.append(QFileInfo(entry.absoluteFilePath() + "/model.obj"));
    std::sort(entries.begin(), entries.end(), [](const QFileInfo &a, const QFileInfo &b) {
        return a.lastModified() > b.lastModified();
    });
    qint64 bytes = 0;
    for (int i = 0; i < entries.size(); ++i) {
        const QDir entry(entries.at(i).absolutePath());
        for (const QFileInfo &file : entry.entryInfoList(QDir::Files))
            bytes += file.size();
        // The newest always stays, however big, so the model just opened
        // reopens quickly.
        if (i > 0 && (i >= m_cacheEntries || bytes > m_cacheBytes))
            QDir(entries.at(i).absolutePath()).removeRecursively();
    }
    // Work folders a crash left behind.
    for (const QFileInfo &work : QDir(m_cacheDirectory).entryInfoList({".convert-*"}, QDir::Dirs | QDir::Hidden))
        if (work.lastModified() < QDateTime::currentDateTime().addDays(-1))
            QDir(work.absoluteFilePath()).removeRecursively();
}

void Loader::start(const QString &path) {
    cancel();
    const int generation = ++m_generation;
    m_running = true;
    m_path = path;
    m_infoDone = m_meshDone = false;
    m_output.clear();
    m_sourceHash.clear();
    m_creatingGeometry = true;
    m_progress = 0;
    emit progressChanged();

    m_ifcConvert = findIfcConvert();
    if (m_ifcConvert.isEmpty()) {
        fail(tr("Gable needs IfcConvert from IfcOpenShell to read IFC geometry, and it isn't installed. "
                "Reinstall Gable, or point GABLE_IFCCONVERT at an IfcConvert binary."));
        return;
    }
    m_infoWatcher.disconnect(this);
    connect(&m_infoWatcher, &QFutureWatcher<Parsed<IfcInfo>>::finished, this, [this, generation] {
        if (generation != m_generation)
            return;
        m_infoDone = true;
        maybeFinish();
    });
    m_infoWatcher.setFuture(QtConcurrent::run([path]() {
        Parsed<IfcInfo> parsed{std::make_shared<IfcInfo>(), QString()};
        if (!parsed.value->load(path, &parsed.error))
            parsed.value.reset();
        return parsed;
    }));

    // The cache key includes the file's bytes. Hashing is the wait on a
    // reopen, and it stays off the window's thread.
    m_hashWatcher.disconnect(this);
    connect(&m_hashWatcher, &QFutureWatcher<QByteArray>::finished, this, [this, generation, path] {
        if (generation != m_generation)
            return;
        m_sourceHash = m_hashWatcher.result();
        if (m_sourceHash.isEmpty()) {
            fail(tr("%1 can't be read.").arg(QFileInfo(path).fileName()));
            return;
        }
        m_cacheEntry = QDir(m_cacheDirectory).filePath(cacheKey(path, m_ifcConvert, m_sourceHash));
        if (QFileInfo::exists(m_cacheEntry + "/model.obj"))
            useCachedMesh();
        else
            beginConversion();
    });
    m_hashWatcher.setFuture(QtConcurrent::run([path] { return contentHash(path); }));
}

void Loader::useCachedMesh() {
    const QString cached = m_cacheEntry + "/model.obj";
    // Touched, so the cache keeps what's opened most recently.
    QFile touch(cached);
    if (touch.open(QIODevice::ReadWrite))
        touch.setFileTime(QDateTime::currentDateTime(), QFileDevice::FileModificationTime);
    setProgress(0.95);
    readMesh(cached);
}

void Loader::beginConversion() {
    // The OBJ lands in the cache, never beside the user's file.
    if (!QDir().mkpath(m_cacheDirectory)) {
        fail(tr("Could not create the cache folder %1.").arg(m_cacheDirectory));
        return;
    }
    m_work = std::make_shared<QTemporaryDir>(QDir(m_cacheDirectory).filePath(".convert-XXXXXX"));
    if (!m_work->isValid()) {
        fail(tr("Could not create a folder to convert the model in: %1").arg(m_work->errorString()));
        return;
    }
    m_process = new QProcess(this);
    m_process->setProcessChannelMode(QProcess::MergedChannels);
    connect(m_process, &QProcess::readyRead, this, [this] {
        if (!m_process)
            return;
        const QByteArray chunk = m_process->readAll();
        // Keep the tail for the error message; the bar redraws in place, and a
        // bar split across reads still has to count.
        m_output = (m_output + chunk).right(64 * 1024);
        if (m_output.contains("Writing geometry") || m_output.contains("writing geometry"))
            m_creatingGeometry = false;
        const double bar = parseProgress(m_output);
        // Creating the geometry is nearly all the work; writing it out is the
        // last stretch.
        if (bar >= 0)
            setProgress(m_creatingGeometry ? bar * 0.85 : 0.85 + bar * 0.1);
    });
    connect(m_process, &QProcess::finished, this, &Loader::conversionFinished);
    connect(m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart && m_running && sender() == m_process)
            fail(tr("IfcConvert could not be started: %1").arg(m_process->errorString()));
    });
    m_process->setWorkingDirectory(m_work->path());
    m_process->start(m_ifcConvert, convertArguments(m_path, m_work->filePath("model.obj")));
}

void Loader::readMesh(const QString &objPath, std::shared_ptr<QTemporaryDir> keep) {
    const int generation = m_generation;
    m_meshWatcher.disconnect(this);
    connect(&m_meshWatcher, &QFutureWatcher<Parsed<Mesh>>::finished, this, [this, generation] {
        if (generation != m_generation)
            return;
        m_meshDone = true;
        maybeFinish();
    });
    m_meshWatcher.setFuture(QtConcurrent::run([objPath, keep]() {
        Parsed<Mesh> parsed{std::make_shared<Mesh>(), QString()};
        if (!readObj(objPath, parsed.value.get(), &parsed.error))
            parsed.value.reset();
        return parsed;
    }));
}

void Loader::conversionFinished(int exitCode, QProcess::ExitStatus status) {
    if (!m_running || sender() != m_process)
        return;
    m_output = (m_output + m_process->readAll()).right(64 * 1024);
    const QString output = QString::fromUtf8(m_output);
    if (status != QProcess::NormalExit) {
        fail(tr("IfcConvert stopped unexpectedly while reading %1.").arg(QFileInfo(m_path).fileName()));
        return;
    }
    QString objPath = m_work->filePath("model.obj");
    if (exitCode != 0 || !QFileInfo::exists(objPath)) {
        // The last error IfcConvert logged says the most.
        QString reason;
        for (const QString &line : output.split(QRegularExpression("[\r\n]"), Qt::SkipEmptyParts))
            if (line.contains("error", Qt::CaseInsensitive))
                reason = line.trimmed();
        fail(reason.isEmpty() ? tr("IfcConvert could not read %1.").arg(QFileInfo(m_path).fileName())
                              : tr("IfcConvert could not read %1: %2").arg(QFileInfo(m_path).fileName(), reason));
        return;
    }

    // Finished, so it becomes a cache entry in one rename; if that fails the
    // model still opens from where it is and isn't cached.
    QDir(m_cacheEntry).removeRecursively();
    if (QDir().rename(m_work->path(), m_cacheEntry)) {
        m_work->setAutoRemove(false);
        m_work.reset();
        objPath = m_cacheEntry + "/model.obj";
        pruneCache();
    }
    setProgress(0.95);
    readMesh(objPath, m_work);
}

void Loader::maybeFinish() {
    if (!m_running || !m_infoDone || !m_meshDone)
        return;
    const auto meshResult = m_meshWatcher.result();
    const auto infoResult = m_infoWatcher.result();
    const auto mesh = meshResult.value;
    const auto info = infoResult.value;
    const QString name = QFileInfo(m_path).fileName();
    if (!mesh) {
        fail(tr("Could not read the geometry IfcConvert made from %1: %2").arg(name, meshResult.error));
        return;
    }
    if (mesh->isEmpty()) {
        fail(tr("%1 has no 3D geometry to show.").arg(name));
        return;
    }

    Result result;
    result.mesh = mesh;
    result.info = info;
    result.path = m_path;
    if (!info)
        result.warning = tr("Properties could not be read from %1: %2").arg(name, infoResult.error);
    m_running = false;
    m_work.reset();
    setProgress(1);
    emit finished(result);
}

void Loader::retireProcess() {
    if (!m_process)
        return;
    QProcess *old = m_process;
    m_process = nullptr;
    old->disconnect(this);
    if (old->state() == QProcess::NotRunning) {
        old->deleteLater();
        return;
    }
    // Detach so destroying the loader does not wait for IfcConvert, and so
    // the next open can start a new process at once.
    old->setParent(nullptr);
    connect(old, &QProcess::finished, old, [old] { old->deleteLater(); });
    connect(old, &QProcess::errorOccurred, old, [old](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            old->deleteLater();
    });
    old->kill();
}

void Loader::fail(const QString &message) {
    m_running = false;
    ++m_generation;
    retireProcess();
    m_work.reset();
    emit failed(message);
}

void Loader::cancel() {
    ++m_generation;
    m_running = false;
    retireProcess();
    // Workers still reading carry on in the background rather than holding
    // up the window: they share nothing with the loader, the mesh worker
    // keeps its own hold on the work folder, and the generation check drops
    // what they find.
    m_infoWatcher.disconnect(this);
    m_meshWatcher.disconnect(this);
    m_hashWatcher.disconnect(this);
    m_work.reset();
}
