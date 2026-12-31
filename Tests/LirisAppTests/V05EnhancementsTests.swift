import AppKit
import LirisCore
import Testing
@testable import LirisApp

@Suite(.serialized) @MainActor
struct V05EnhancementsTests {
    @Test func offsetNudgeClampsRoundsAndResets() {
        let model = AppModel()
        model.startDemo()
        defer { model.disconnect(clear: true) }

        model.nudgeOffset(0.2)
        model.nudgeOffset(0.2)
        #expect(abs(model.offset - 0.4) < 0.001)

        model.nudgeOffset(20)
        #expect(model.offset == 10)

        model.nudgeOffset(-30)
        #expect(model.offset == -10)

        model.nudgeOffset(.nan)
        #expect(model.offset == -10)

        model.resetOffset()
        #expect(model.offset == 0)
    }

    @Test func menuBarLyricPreviewRespectsFlagsAndTruncation() {
        let model = AppModel()
        let defaults = UserDefaults.standard
        let previousEnabled = defaults.object(forKey: "menuBarLyricsEnabled")
        defer {
            if let previousEnabled { defaults.set(previousEnabled, forKey: "menuBarLyricsEnabled") }
            else { defaults.removeObject(forKey: "menuBarLyricsEnabled") }
            model.disconnect(clear: true)
        }

        let longLyrics = "[00:00.00]This is a deliberately very long synced lyric line for menu bar truncation testing"
        model.select(LyricsRecord(id: -10, trackName: "Test", artistName: "Artist", duration: 60, syncedLyrics: longLyrics))
        model.menuBarLyricsEnabled = false
        model.togglePlayback() // start manual timer
        #expect(model.menuBarLyricPreview == nil)

        model.menuBarLyricsEnabled = true
        let preview = model.menuBarLyricPreview
        #expect(preview != nil)
        #expect((preview?.count ?? 0) <= 34)
        #expect(preview?.hasSuffix("…") == true)

        model.togglePlayback() // pause
        #expect(model.menuBarLyricPreview == nil)
    }

    @Test func corruptedUserDefaultsAreSafelyClamped() {
        let defaults = UserDefaults.standard
        let prevFont = defaults.object(forKey: "fontSize")
        let prevOpacity = defaults.object(forKey: "opacity")
        defer {
            if let prevFont { defaults.set(prevFont, forKey: "fontSize") } else { defaults.removeObject(forKey: "fontSize") }
            if let prevOpacity { defaults.set(prevOpacity, forKey: "opacity") } else { defaults.removeObject(forKey: "opacity") }
        }

        defaults.set(999.0, forKey: "fontSize")
        defaults.set(-5.0, forKey: "opacity")
        let model = AppModel()
        #expect(model.fontSize == 42)
        #expect(model.opacity == 0.15)
    }

    @Test func overlayValidatedFrameClampsAndRejectsOffscreenSlivers() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let minSize = NSSize(width: 360, height: 76)
        let maxSize = NSSize(width: 1200, height: 400)

        // Completely off-screen -> nil
        #expect(OverlayController.validatedFrame(NSRect(x: 2000, y: 2000, width: 600, height: 180), minSize: minSize, maxSize: maxSize, screens: [screen]) == nil)

        // 1px sliver on-screen -> nil
        #expect(OverlayController.validatedFrame(NSRect(x: 1439, y: 400, width: 600, height: 180), minSize: minSize, maxSize: maxSize, screens: [screen]) == nil)

        // Oversized and partially overhanging -> clamped to screen & maxSize
        let clamped = OverlayController.validatedFrame(NSRect(x: -50, y: 700, width: 1600, height: 500), minSize: minSize, maxSize: maxSize, screens: [screen])
        #expect(clamped != nil)
        if let clamped {
            #expect(clamped.width == 1200)
            #expect(clamped.height == 400)
            #expect(clamped.minX >= screen.minX)
            #expect(clamped.maxY <= screen.maxY)
        }
    }

    @Test func copyLyricsActionsWorkOnDemoTrack() {
        let model = AppModel()
        model.startDemo()
        defer { model.disconnect(clear: true) }

        #expect(model.copyCurrentLyric())
        let current = NSPasteboard.general.string(forType: .string) ?? ""
        #expect(!current.isEmpty)

        #expect(model.copyAllLyrics())
        let all = NSPasteboard.general.string(forType: .string) ?? ""
        #expect(all.contains("A note hangs in the air"))
        #expect(all.contains("This song is ours to keep"))
    }
}
