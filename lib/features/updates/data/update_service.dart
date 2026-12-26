/// What Google Play says about updates for this install.
enum UpdateCheckResult {
  /// This is the newest version on the user's Play track.
  upToDate,

  /// A newer version can be installed now.
  available,

  /// An immediate update started earlier didn't finish (e.g. the app was closed); resume it.
  inProgress,

  /// A background (flexible) download is under way.
  downloading,

  /// A background download finished and is waiting to be installed.
  downloaded,

  /// Not installed from Google Play (a `flutter run` or sideloaded build), or Play is missing.
  notFromPlay,

  /// Play couldn't be reached.
  failed,
}

/// How an install attempt ended.
enum UpdateInstallResult { started, declined, failed }

/// Progress of a background (flexible) download, as Play reports it. The plugin gives no
/// byte counts, so the page shows an indeterminate state.
enum UpdateDownloadState { pending, downloading, downloaded, failed, canceled }

/// When One Dialer checks Google Play for updates on its own, at launch
/// (Software update › Auto download).
enum AutoUpdateCheck { never, wifiOnly, always }

/// What network the phone is on: any at all (a check needs one), and whether it's
/// unmetered (for [AutoUpdateCheck.wifiOnly]).
abstract class NetworkStatus {
  Future<bool> isConnected();
  Future<bool> onUnmeteredNetwork();
}

/// Used in tests: always on Wi-Fi.
class AnyNetworkStatus implements NetworkStatus {
  const AnyNetworkStatus();

  @override
  Future<bool> isConnected() async => true;

  @override
  Future<bool> onUnmeteredNetwork() async => true;
}

/// Wi-Fi or ethernet counts as unmetered. If the plugin fails, assume connected (Play then
/// says whether it can be reached) but metered.
abstract class UpdateService {
  Future<UpdateCheckResult> check();

  /// The versionCode Play offers, after a [check] that found an update; null otherwise.
  int? get availableVersionCode;

  /// Opens Play's full-screen updater. Only valid right after [check] returned
  /// [UpdateCheckResult.available] or [UpdateCheckResult.inProgress].
  Future<UpdateInstallResult> installNow();

  /// Asks Play to download the update in the background, after its small confirmation
  /// sheet. Completes once the download has finished, or when the user declines.
  /// Only valid right after [check] returned [UpdateCheckResult.available].
  Future<UpdateInstallResult> startDownload();

  /// Background download progress, while one runs.
  Stream<UpdateDownloadState> get downloadStates;

  /// Installs a finished background download. Play shows a brief screen and restarts the app.
  Future<bool> installDownloaded();
}

/// Used in tests and on platforms without Google Play.
class NoopUpdateService implements UpdateService {
  @override
  Future<UpdateCheckResult> check() async => UpdateCheckResult.notFromPlay;

  @override
  int? get availableVersionCode => null;

  @override
  Future<UpdateInstallResult> installNow() async => UpdateInstallResult.failed;

  @override
  Future<UpdateInstallResult> startDownload() async => UpdateInstallResult.failed;

  @override
  Stream<UpdateDownloadState> get downloadStates => const Stream.empty();

  @override
  Future<bool> installDownloaded() async => false;
}

/// Google Play In-App Updates: a background (flexible) download when Play allows one, its
/// full-screen (immediate) updater otherwise. Needs a foreground activity, so call it after
/// the first frame, not during startup.
/// This fork checks no update server and asks Play nothing: it is always "up to date".
class PlayUpdateService implements UpdateService {
  PlayUpdateService();

  static const playStoreInstaller = 'com.android.vending';

  /// No installer lookup any more (it was Play's); null means "not known".
  static Future<String?> installerStore() async => null;

  final _noop = NoopUpdateService();

  @override
  Future<UpdateCheckResult> check() => _noop.check();

  @override
  Future<UpdateInstallResult> installNow() => _noop.installNow();

  @override
  Future<UpdateInstallResult> startDownload() => _noop.startDownload();

  @override
  Stream<UpdateDownloadState> get downloadStates => _noop.downloadStates;

  @override
  Future<bool> installDownloaded() => _noop.installDownloaded();

  @override
  int? get availableVersionCode => null;
}
