/// Choosing a custom archive folder (e.g. one synced by Syncthing) needs the
/// MANAGE_EXTERNAL_STORAGE ("All files access") permission on Android 11+.
/// The sideload build carries it, so the option is always available.
const bool kCustomStorageSupported = true;

/// Optional X (Twitter) OAuth 2.0 Client ID baked in at build time via
/// `--dart-define=TWITTER_CLIENT_ID=…`. Empty in normal builds, which ask the
/// reader for their own Client ID instead. It's a public PKCE client id, not a
/// secret.
const String kBuiltInTwitterClientId =
    String.fromEnvironment('TWITTER_CLIENT_ID');
