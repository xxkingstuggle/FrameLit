# Privacy in the development build

FrameLit uses macOS Accessibility APIs to identify applications and move or resize windows. The bounded diagnostic files in `~/Library/Logs/FrameLit/` exclude window titles, application names and paths, pointer coordinates, and shortcut contents. Some older `NSLog` calls still include window titles in macOS's unified log. No analytics or crash-upload service is configured in this codebase.

Preferences and command layouts are stored locally in `com.xxkingstuggle.FrameLit`. The optional iCloud preference synchronisation code uses Apple's key-value storage API. Cloud synchronisation requires a correctly provisioned build and has not been verified for this project; the current development-signed build has no iCloud entitlement.

On the first normal launch, FrameLit copies only its known preferences and legacy shortcut keys from `com.xxkingstuggle.FrameLift`, together with the enlarged-editor window frame. Existing FrameLit values take precedence. The old preferences and log files stay in place. Resetting FrameLit preserves the migration marker, and injected test stores skip this migration.

Help and support actions open this project's GitHub pages in the user's browser. Login-item registration is controlled by the launch-at-login preference. App Store review requests are disabled for the independent development build.

This describes the current source and is not a claim that the development build has completed a security or privacy certification.
