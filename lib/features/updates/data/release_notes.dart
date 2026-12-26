import '../../../core/config/changelog.dart';


export 'release_notes_json.dart';

/// This fork has no update server: there are no release notes to fetch, and no HTTP client in
/// the app at all.
Future<ChangelogEntry?> fetchReleaseNotes(int code) async => null;
