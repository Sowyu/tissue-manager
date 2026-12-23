import Foundation
import Testing
@testable import TissueManager

@Test func versionsCompareByNumber() {
    #expect(Updater.isNewer("1.10", than: "1.9") && Updater.isNewer("2", than: "1.9.9") && Updater.isNewer("1.1.1", than: "1.1"))
    #expect(!Updater.isNewer("1.1", than: "1.1") && !Updater.isNewer("1.0", than: "1.1"))
}

@Test func readsAGitHubRelease() {
    let json = #"{"tag_name":"v1.2","html_url":"https://github.com/a/b/releases/tag/v1.2","assets":[{"name":"notes.txt","browser_download_url":"https://x.y/n"},{"name":"App-1.2.dmg","browser_download_url":"https://x.y/a.dmg"}]}"#
    let release = Updater.parse(Data(json.utf8))
    #expect(release?.version == "1.2" && release?.image.absoluteString == "https://x.y/a.dmg")
    #expect(Updater.parse(Data(#"{"message":"Not Found"}"#.utf8)) == nil)
}

@MainActor @Test func onlyPassingPlacesAreTemporary() {
    let home = "/Users/me"
    for path in ["/Volumes/Tissue Manager/Tissue Manager.app", "/Users/me/Downloads/Tissue Manager.app", "/private/var/folders/x/AppTranslocation/1/d/Tissue Manager.app"] {
        #expect(Placement.isTemporary(path, home: home))
    }
    for path in ["/Applications/Tissue Manager.app", "/Users/me/Applications/Tissue Manager.app", "/Users/me/Code/build/Tissue Manager.app"] {
        #expect(!Placement.isTemporary(path, home: home))
    }
}
