import Foundation
import SearchCore

// Builds a small folder tree in a temp folder and checks what search returns. Exits 1 on any failure.

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok   \(what)" : "FAIL \(what)")
    if !ok { failures += 1 }
}

let root = FileManager.default.temporaryDirectory.appendingPathComponent("fscheck-\(UUID().uuidString)").path
func make(_ path: String, _ text: String = "") {
    let url = URL(fileURLWithPath: root + "/" + path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! text.write(to: url, atomically: true, encoding: .utf8)
}
make("Documents/Report.pdf")
make("Documents/old/report-draft.txt")
make("Documents/Café menu.txt")
make("Documents/ripe plan.txt")
make("Documents/taiga notes.txt")
make("projects/my-report-tool/notes.md")
make("projects/app/.gitignore", "secrets/\n*.log\n/out\n")
make("projects/app/secrets/key.txt")
make("projects/app/server.log")
make("projects/app/out/report.txt")
make("projects/app/src/out/kept.txt")
make("projects/app/node_modules/report.js")
make("projects/app/.hidden/report.txt")
make("linked-worktree/.git", "gitdir: elsewhere")
make("linked-worktree/report.txt")
defer { try? FileManager.default.removeItem(atPath: root) }

// Two names that score the same: the more recently modified one must come first.
make("Music/a/song.mp3")
make("Music/b/song.mp3")
try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: root + "/Music/a/song.mp3")

let index = FileIndex(root: root)
index.rebuild()
let names = { (query: String) in index.search(query).map { URL(fileURLWithPath: $0).lastPathComponent } }

check(names("report").first == "Report.pdf", "exact name ranks first, ignoring case and extension")
check(names("report") == ["Report.pdf", "report-draft.txt", "my-report-tool"], "only real matches, nothing ignored")
check(names("draft report") == ["report-draft.txt"], "every word must match, in any order")
check(names("cafe") == ["Café menu.txt"], "accents do not matter")
check(names("key").isEmpty && names("server").isEmpty, ".gitignore folder and glob lines are skipped")
check(names("kept") == ["kept.txt"], "/out skips only the top-level out folder")
check(names("report old") == ["report-draft.txt"], "other words can match folders above the file")
check(names("documents/old/report") == ["report-draft.txt"], "a typed path works like words")
check(names("report documents").first == "Report.pdf", "a closer, shorter name still ranks first through folders")
check(index.search("song").first?.hasSuffix("/b/song.mp3") == true, "a tie goes to the most recently modified")
index.recordOpen(root + "/Music/a/song.mp3")
check(index.search("song").first?.hasSuffix("/a/song.mp3") == true, "a tie goes first to the file you opened more")
check(names("rprtpdf") == ["Report.pdf"], "fuzzy: letters in order with gaps match")
check(names("menu cfe") == ["Café menu.txt"], "fuzzy works next to a plain word")
check(names("rep").last == "ripe plan.txt", "fuzzy matches rank below every plain match")
check(names("rp").isEmpty, "words under 3 letters are never fuzzy")
make("Documents/tsconfig.base.json")
index.refresh([root + "/Documents"])
check(names("tsiga").first == "taiga notes.txt", "a wrong letter is a typo, and one typo beats letters scattered across a name")
check(names("taga") == ["taiga notes.txt"], "a missing letter is a typo")
check(names("taigga") == ["taiga notes.txt"], "an extra letter is a typo")
check(names("tiaga").first == "taiga notes.txt", "two swapped letters are one typo")
check(names("tgi").isEmpty, "words under 4 letters allow no typos")
check(names("tsgia").isEmpty, "words under 8 letters allow only 1 typo")
check(names("ripe plam").first == "ripe plan.txt", "a typo works next to a plain word")
check(names("zzz").isEmpty && names(" ").isEmpty, "no match and empty query return nothing")

make("Documents/new report.txt")
try! FileManager.default.removeItem(atPath: root + "/Documents/old")
index.refresh([root + "/Documents"])
check(names("report") == ["Report.pdf", "my-report-tool", "new report.txt"], "refresh adds new files and drops a deleted folder's contents")

make("Documents/deep/er/report-deep.txt")
try! FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: root + "/Documents")
index.refreshChangedFolders(under: [root + "/Documents"])
check(names("report deep") == ["report-deep.txt"] && names("new report").count == 1, "checking a folder's modified times finds new files deep down and keeps the rest")

let savedFile = URL(fileURLWithPath: root + "/saved.bin")
index.save(to: savedFile)
let reloaded = FileIndex(root: root)
check(reloaded.load(from: savedFile) && reloaded.search("report") == index.search("report"), "saved index loads back the same")
check(reloaded.search("song").first?.hasSuffix("/a/song.mp3") == true, "open counts are saved")
make("Documents/after reload.txt")
reloaded.refresh([root + "/Documents"])
check(reloaded.search("after reload").count == 1, "a loaded index still picks up changes")
check(!FileIndex(root: "/elsewhere").load(from: savedFile), "a saved index for another folder is refused")
let beforeBrokenLoad = reloaded.search("report")
try! Data([2, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 255, 255, 255, 255, 255, 255, 255, 255, 0]).write(to: savedFile)
check(!reloaded.load(from: savedFile) && reloaded.search("report") == beforeBrokenLoad, "a broken file is refused and changes nothing")

// Use fixed visit ages well away from the ranking cutoffs, without waiting between opens.
func writeOpenHistory(lastOpened: [UInt32]? = nil) {
    let filenames = [root, "removed.txt", "melody-a.mp3", "melody-b.mp3", "track-a.mp3", "track-b.mp3"]
    let header: [UInt64] = [lastOpened == nil ? 3 : 4, 0, UInt64(filenames.count)]
    let parents: [Int32] = [-1, 0, 0, 0, 0, 0]
    let modified: [UInt32] = [0, 0, 2, 1, 2, 1]
    let counts: [UInt16] = [0, 0, 1, 3, 1, 17]
    let kinds: [UInt8] = [2, 0, 0, 0, 0, 0]
    var data = Data()
    header.withUnsafeBytes { data.append(contentsOf: $0) }
    parents.withUnsafeBytes { data.append(contentsOf: $0) }
    modified.withUnsafeBytes { data.append(contentsOf: $0) }
    counts.withUnsafeBytes { data.append(contentsOf: $0) }
    lastOpened?.withUnsafeBytes { data.append(contentsOf: $0) }
    data.append(contentsOf: kinds)
    data.append(contentsOf: (filenames.joined(separator: "\0") + "\0").utf8)
    try! data.write(to: savedFile)
}

writeOpenHistory()
let openHistory = FileIndex(root: root)
check(openHistory.load(from: savedFile), "the previous index format still loads")
check(openHistory.search("melody").first == root + "/melody-b.mp3", "opens with unknown dates still count")
openHistory.save(to: savedFile)
check(openHistory.load(from: savedFile) && openHistory.search("melody").first == root + "/melody-b.mp3",
      "the old open counts survive saving in the new format")

let now = Date().timeIntervalSince1970
let recent = UInt32(now - 300)
let old = UInt32(now - 14 * 86_400)
writeOpenHistory(lastOpened: [0, 0, recent, old, recent, old])
check(openHistory.load(from: savedFile), "the index loads saved open dates")
check(openHistory.search("melody").first == root + "/melody-a.mp3", "one recent open beats three older opens")
check(openHistory.search("track").first == root + "/track-b.mp3", "seventeen older opens beat one recent open")

// Refresh removes the first child. Saving now shifts the remaining entries to new positions.
for name in ["melody-a.mp3", "melody-b.mp3", "track-a.mp3", "track-b.mp3"] { make(name) }
openHistory.refresh([root])
openHistory.save(to: savedFile)
let savedHistory = FileIndex(root: root)
check(savedHistory.load(from: savedFile) && savedHistory.search("melody").first == root + "/melody-a.mp3"
      && savedHistory.search("track").first == root + "/track-b.mp3", "open counts and dates stay with their files after saving")

// "after reload.txt" was added without telling `index`, as when macOS drops its change events.
try! FileManager.default.removeItem(atPath: root + "/Documents/new report.txt")
try! FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: root + "/Documents")  // later than the check above set
check(index.search("after reload").isEmpty, "the index has not seen the missed change yet")
index.refreshChangedFolders(under: [root])
check(index.search("after reload").count == 1 && names("new report").isEmpty, "refreshChangedFolders finds files added and removed in folders whose modified time changed")

// Other roots, like /Applications, are searched with the root as one index.
let apps = root + "/Zebra"
make("Zebra/Calculator.app/Contents/Info.plist")
make("Zebra/Utilities/Terminal.app/Contents/Info.plist")
make("Zebra/Chess.app/Contents/Info.plist")
make("Zebra/Google Chrome.app/Contents/Info.plist")
let withApps = FileIndex(root: root + "/Documents", otherRoots: [apps])
withApps.rebuild()
let appNames = { (query: String) in withApps.search(query).map { URL(fileURLWithPath: $0).lastPathComponent } }
check(appNames("calc") == ["Calculator.app"] && appNames("terminal") == ["Terminal.app"], "apps in another root are found, but not their insides")
check(appNames("taiga") == ["taiga notes.txt"], "the root is still searched")
check(appNames("ch").first == "Chess.app", "the stronger text match leads before either app is opened")
withApps.recordOpen(apps + "/Google Chrome.app")
check(appNames("ch").first == "Google Chrome.app", "one open promotes an app that matches at a word start")
withApps.recordOpen(apps + "/Chess.app")
withApps.recordOpen(apps + "/Chess.app")
check(appNames("ch").first == "Chess.app", "the more frequently opened app ranks first")
withApps.recordOpen(apps + "/Google Chrome.app")
withApps.recordOpen(apps + "/Google Chrome.app")
check(appNames("ch").first == "Google Chrome.app", "the higher open count can beat a stronger text match")
make("Documents/calc.txt")
withApps.refresh([root + "/Documents"])
check(appNames("calc") == ["Calculator.app", "calc.txt"], "an app ranks above even a file named just what was typed")
make("Documents/app ideas.txt")
withApps.refresh([root + "/Documents"])
check(appNames("app").first == "app ideas.txt", "every app ends in .app, but that alone does not put apps first")
check(appNames("zebra calc").isEmpty, "another root's own path does not count as a folder above")
make("Zebra/Notes.app/Contents/Info.plist")
make("Zebra/Chrome.app/Contents/Info.plist")
withApps.refresh([apps])
check(appNames("notes app") == ["Notes.app"], "a new app shows up when its folder changes")
check(appNames("chrome") == ["Chrome.app", "Google Chrome.app"], "an exact app name outranks a more frequently opened word match")
withApps.save(to: savedFile)
let reloadedWithApps = FileIndex(root: root + "/Documents", otherRoots: [apps])
check(reloadedWithApps.load(from: savedFile), "a saved index with other roots loads back")
check(reloadedWithApps.search("ch").first == apps + "/Google Chrome.app", "app ranking remembers opens after reloading the index")
check(!FileIndex(root: root + "/Documents").load(from: savedFile), "a saved index with different roots is refused, so it is built again")

// Described search: the parser, the keyword scorer, then both on real files.
let parser = SmartQueryParser()
let described = parser.parse("Latest résumé that mentions pharmacy")
check(described.nameWords == [["resume", "cv", "curriculum"]] && described.contentWords == ["pharmacy"] && described.newestFirst,
      "a description splits into name words with stand-ins, content words, and newest first")
check(parser.parse("resume pharmacy").contentWords == ["resume", "pharmacy"], "without a linking word, the first word names the file and every word is searched inside")
let kindOnly = parser.parse("pdf about taxes")
check(kindOnly.nameWords.isEmpty && kindOnly.extensions == ["pdf"] && kindOnly.contentWords == ["taxes"], "kind words become extension filters")
check(parser.parse("the of a").isEmpty, "filler words alone describe nothing")
check(parser.parse("notes about excel formulas").extensions.isEmpty, "kind words after a linking word are searched for, not filters")

let scored = KeywordScorer().score(["pharmacy " + String(repeating: "pharmacy ", count: 40), "pharmacist intern", nil, "barista"],
                                   against: ["pharmacy", "intern"])
check(scored[1].score > scored[0].score, "a file holding every described word beats one repeating a single word")
check(scored[0].score > 0 && scored[2] == .none && scored[3] == .none, "unreadable and unmatched files score zero")
check(scored[1].snippet == "pharmacist intern", "the snippet is the matching line")
let nursing = KeywordScorer().score(["Registered Nurse", "Barista"], against: ["nursing"])
check(nursing[0].score > 0 && nursing[1] == .none, "word endings fold together, so nursing finds nurse")

make("smart/Resume 2023.txt", "Barista\nCoffee shop, two years")
make("smart/Resume 2024.txt", "Experience\nPharmacy technician intern at Walgreens\nCPR certified")
make("smart/old/cv.txt", "Volunteer at the hospital pharmacy")
make("smart/pharmacy notes.txt", "Not a resume")
try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400 * 400)], ofItemAtPath: root + "/smart/old/cv.txt")
try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400 * 30)], ofItemAtPath: root + "/smart/Resume 2023.txt")
let smartIndex = FileIndex(root: root + "/smart")
smartIndex.rebuild()
let smart = SmartSearch()
func describe(_ text: String) -> [SmartResult] {
    let query = smart.parse(text)
    return smart.rank(smartIndex.smartCandidates(for: query, limit: smart.maxCandidates), for: query) ?? []
}
let latest = describe("latest resume that mentions pharmacy").map { URL(fileURLWithPath: $0.path).lastPathComponent }
check(latest == ["Resume 2024.txt", "cv.txt", "Resume 2023.txt"], "matching contents first, newest first, stand-in names included, others last")
check(describe("resume about pharmacy").first { $0.path.hasSuffix("Resume 2024.txt") }?.snippet == "Pharmacy technician intern at Walgreens",
      "results carry the matching line")
check(describe("resume about barista coffee").first.map { URL(fileURLWithPath: $0.path).lastPathComponent } == "Resume 2023.txt",
      "without newest first, the best content match leads")
check(describe("pdf about pharmacy").isEmpty, "a kind filter with no files of that kind finds nothing")
check(describe("text about walgreens").first.map { URL(fileURLWithPath: $0.path).lastPathComponent } == "Resume 2024.txt",
      "with no name words, the newest readable files of the kind are searched")
check(smart.rank([root + "/smart/Resume 2024.txt"], for: smart.parse("resume about pharmacy"), isCancelled: { true }) == nil,
      "a cancelled search returns nothing")

make("smart/Resumes/jane.txt", "Hospice volunteer coordinator")
smartIndex.refresh([root + "/smart"])
check(describe("resume about hospice").first?.path.hasSuffix("/Resumes/jane.txt") == true,
      "files in a folder named like the description are candidates too")
try! "Pharmacy intern".write(toFile: root + "/smart/windows.txt", atomically: true, encoding: .utf16)
check(FileTextReader().text(at: root + "/smart/windows.txt", maxCharacters: 100) == "Pharmacy intern", "UTF-16 text files are read")

exit(failures == 0 ? 0 : 1)
