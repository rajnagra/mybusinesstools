Nearby Chat is turned off for now. Its code is kept here, outside the app target, so none of it ships.
To bring it back: move `Chat` into `MyBusinessTools/`, add its tab in `MyBusinessToolsApp.swift`, and restore
`NSLocalNetworkUsageDescription` and `NSBonjourServices` (`_mbt-chat._tcp`, `_mbt-chat._udp`) in `Config/Info.plist`.
