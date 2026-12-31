// Spec section 45, native Mac app: which build counts as newer, and that only a build signed like the app replaces it.
// It works on copies in a temporary folder, never on the installed app.
// Run: xcrun swiftc -parse-as-library PlannerApp/Services/AppVersion.swift tia_lahlahopc/Services/SelfUpdateFiles.swift scripts/test-self-update.swift -o /tmp/lahlah-self-update-tests && /tmp/lahlah-self-update-tests
// With the path of a signed app as argument, it also swaps a copy of that app for real.
import Foundation

@main
struct SelfUpdateTests {
    static var failed = 0, passed = 0
    static func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
    }

    static func main() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "self-update-\(UUID().uuidString)")

        func app(_ name: String, _ version: String, _ build: String) throws -> URL {
            let url = folder.appending(path: "\(name).app")
            try files.createDirectory(at: url.appending(path: "Contents"), withIntermediateDirectories: true)
            let info: NSDictionary = ["CFBundleShortVersionString": version, "CFBundleVersion": build]
            try info.write(to: url.appending(path: "Contents/Info.plist"))
            return url
        }

        let old = try app("old", "4.30", "113")
        for (version, build, expected) in [("4.31", "114", "4.31"), ("4.30", "114", "4.30 (114)"), ("4.30", "113", nil), ("4.30", "112", nil), ("4.29", "200", nil), ("junk", "999", nil)] as [(String, String, String?)] {
            let new = try app("new", version, build)
            check(SelfUpdateFiles.newer(at: new, than: old) == expected, "\(version) (\(build)) over 4.30 (113) is \(expected ?? "nothing")")
        }
        check(SelfUpdateFiles.newer(at: folder.appending(path: "none.app"), than: old) == nil, "no build is waiting")

        check(SelfUpdateFiles.canUpdate(URL(filePath: "/Applications/TIA LahLah OPC.app")), "the installed app updates itself")
        check(!SelfUpdateFiles.canUpdate(URL(filePath: "/x/Build/Products/Debug/TIA LahLah OPC.app")), "a build folder copy does not")
        check(!SelfUpdateFiles.canUpdate(URL(filePath: "/Volumes/TIA LahLah OPC/TIA LahLah OPC.app")), "a copy on the disk image does not")

        check(SelfUpdateFiles.words(.ready("4.31")) == "New version 4.31 is available. Restart to update.", "the words for ready")
        check(SelfUpdateFiles.words(.current) == "TIA LahLah OPC is up to date.", "the words for up to date")
        check(SelfUpdateFiles.words(.failed("it is not signed like this app")) == "The update could not be used: it is not signed like this app", "the words for a refusal")

        if let path = CommandLine.arguments.dropFirst().first {
            let real = URL(filePath: path)
            let requirement = SelfUpdateFiles.code(at: real).flatMap(SelfUpdateFiles.requirement(of:))
            check(requirement != nil, "the signed app has a signature to compare with")

            // An unsigned folder stands in for the installed app; the signed copy must take its place.
            let installed = try app("installed", "4.30", "113")
            try SelfUpdateFiles.install(real, over: installed, requirement: requirement)
            check(files.contentsEqual(atPath: installed.appending(path: "Contents/Info.plist").path, andPath: real.appending(path: "Contents/Info.plist").path), "the new version is in place")
            check(SelfUpdateFiles.isOurs(installed, requirement: requirement), "and it is whole")
            check(try files.contentsOfDirectory(atPath: folder.path).allSatisfy { !$0.hasPrefix(".") }, "nothing is left behind")

            // One changed file, and somebody else's app.
            let changed = folder.appending(path: "changed.app")
            try files.copyItem(at: real, to: changed)
            try Data("x".utf8).write(to: changed.appending(path: "Contents/Resources/extra.txt"))
            for (bad, what) in [(changed, "a changed copy"), (URL(filePath: "/System/Applications/Calculator.app"), "another developer's app"), (old, "an unsigned app")] {
                let target = try app("target", "4.30", "113")
                do { try SelfUpdateFiles.install(bad, over: target, requirement: requirement); check(false, "\(what) is refused") } catch { check(true, "\(what) is refused") }
                check(SelfUpdateFiles.newer(at: old, than: target) == nil && files.fileExists(atPath: target.appending(path: "Contents/Info.plist").path), "\(what): the installed app is untouched")
            }
        }
        try? files.removeItem(at: folder)
        print(failed == 0 ? "OK: \(passed) checks passed" : "\(failed) FAILED, \(passed) passed")
        exit(failed == 0 ? 0 : 1)
    }
}
