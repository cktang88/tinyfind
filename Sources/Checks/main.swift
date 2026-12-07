import CoreGraphics
import CoreText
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
make("Music/kiwi old.txt")
make("Music/kiwi plum newer.md")
try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: root + "/Music/kiwi old.txt")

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
check(names("kiwi") == ["kiwi plum newer.md", "kiwi old.txt"], "the last edited ranks above a shorter name when the match is as good")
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
make("code/src/source.c")
make("code/other/source.c")
index.refresh([root])
check(names("src").filter { $0 == "source.c" }.count == 2, "a loose name match counts even when a folder above holds the word")
make("Notes/zuck is the only man with zero sunk cost bias and it is extra.txt")
index.refresh([root])
check(!names("klara").contains("zuck is the only man with zero sunk cost bias and it is extra.txt"),
      "a loose match must be compact: letters scattered across a long name do not match")
check(FileIndex.missingCosts([3, 1], names: 30).allSatisfy { $0 == nil },
      "words about as rare as each other must all match")
let costs = FileIndex.missingCosts([2, 40_000, 30_000, 900], names: 650_000)
check(costs[0] == nil && costs[1]! < costs[3]! && costs[3]! < 1000,
      "a word 4 times as common as the rarest may be missing, the more common the cheaper")
for i in 0..<30 { make("Notes/the plan \(i).txt") }
make("Notes/Klara essay.docx")
make("Notes/the zero sunk cost and klaxon area.txt")
index.refresh([root + "/Notes"])
check(names("klara the").first == "Klara essay.docx",
      "a rare word in the name beats a common word that matches while the rare one only matches loosely")
// The files from a real "klara and the sun" search: one name holds the rare word, the rest only common ones.
for name in ["rohit on X Zuck is the only man with zero sunk cost bias and it's extra.txt",
             "Okara on X Today we're introducing the world's first AI CMO.txt",
             "Klaas on X never say career break or unemployed just slap one of these.txt",
             "Rebecca Sun Resume.pdf", "Sun Ray Resume.pdf", "Xinglong Sun Resume.pdf", "sun.jpg", "light-sun.ts",
             "Sunday plans.txt", "sunset.png", "The Brothers Sun.txt", "sunflower.jpg", "Sun Valley trip.txt"] {
    make("Notes/" + name)
}
for i in 0..<15 { make("Notes/notes and ideas \(i).txt") }
make("Notes/Klara Essay Contest Japanese Game Show.docx")
index.refresh([root + "/Notes"])
check(Set(names("klara and the sun").prefix(2)) == ["Klara Essay Contest Japanese Game Show.docx", "Klara essay.docx"],
      "klara and the sun: the names with the rare word come first, though they lack the common words")
check(names("sun resume").count == 3 && names("sun resume").allSatisfy { $0.contains("Sun") && $0.contains("Resume") },
      "words about as common as each other must still all match")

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

// The running app keeps its index in a LiveIndex. An open must reach the saved file without a clean quit.
let liveFile = URL(fileURLWithPath: root + "/live.bin")
let live = LiveIndex(root: root + "/Documents", otherRoots: [apps], savedFile: liveFile, modelFolder: URL(fileURLWithPath: root + "/no-models"))
func waitForLiveIndex() {  // a search runs after everything queued before it
    var searched = false
    live.search("ch") { _ in searched = true }
    while !searched { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}
live.start()
waitForLiveIndex()
RunLoop.main.run(until: Date().addingTimeInterval(1))  // the save after replaying file events at start
live.recordOpen(apps + "/Google Chrome.app")
waitForLiveIndex()
let afterKill = FileIndex(root: root + "/Documents", otherRoots: [apps])
check(afterKill.load(from: liveFile) && afterKill.search("ch").first == apps + "/Google Chrome.app", "an open is saved right away, so a killed app still remembers it")

let cursorFile = URL(fileURLWithPath: root + "/cursor.bin")
let cursorIndex = FileIndex(root: root + "/Documents")
cursorIndex.rebuild()
let startID = cursorIndex.eventID
cursorIndex.apply(FolderWatcher.Changes(folders: [], foldersToRescan: [root + "/Documents"], lastEventID: startID + 100))
cursorIndex.apply(FolderWatcher.Changes(folders: [], lastEventID: startID + 200))
cursorIndex.save(to: cursorFile)
let afterCursorSave = FileIndex(root: root + "/Documents")
check(afterCursorSave.load(from: cursorFile) && afterCursorSave.eventID == startID, "a save while lost changes wait for their rescan keeps the old event id, so the next start replays them")
cursorIndex.refreshChangedFolders(under: [root + "/Documents"])
check(cursorIndex.eventID == startID + 200, "the event id moves on once the lost changes are rescanned")

// Described search's first pass.
check(stems(in: "tires") == stems(in: "tire") && stems(in: "studies") == stems(in: "study"), "plural words meet their singular")
check(stems(in: "internet") != stems(in: "international") && stems(in: "internet") != stems(in: "internship")
      && stems(in: "statement") == stems(in: "statements"), "long words stay distinct while statement matches its plural")
check(stems(in: "the file about a doc").isEmpty, "filler and short words are not searched")
check(fused([[1, 2, 3], [3, 4]]) == [3, 1, 2, 4], "fusion favors files in both lists, then keeps first-seen order on ties")
let older = Date(timeIntervalSince1970: 1_000_000), newer = Date(timeIntervalSince1970: 2_000_000)
let bankSummary = FileSummary(modified: older, inRepo: false, words: stems(in: "international statement"), vector: [])
let providerSummary = FileSummary(modified: newer, inRepo: false, words: stems(in: "internet bill"), vector: [])
check(FirstPass.rankByWords(Set(stems(in: "internet statement")), [bankSummary, providerSummary]) == [1, 0],
      "an international statement does not outrank a newer internet bill as a full word match")
let inRepo = FileSummary(modified: newer, inRepo: true, words: stems(in: "budget tracker"), vector: [1, 0])
let outside = FileSummary(modified: older, inRepo: false, words: stems(in: "budget"), vector: [0.6, 0.8])
check(FirstPass.rankByWords(Set(stems(in: "budget tracker")), [inRepo, outside]) == [1, 0], "word matches outside git repos come first")
check(FirstPass.rankBySimilarity([1, 0], [inRepo, outside]) == [1], "files in git repos are left out of the similarity list")
let weak = FileSummary(modified: older, inRepo: false, words: stems(in: "budget"), vector: [0.02, 0.9998])
check(FirstPass.rankBySimilarity([1, 0], [weak, outside]) == [1], "very weak semantic matches are omitted")
check(FirstPass.rankByWords(Set(stems(in: "budget")), [weak]) == [0], "a real word match can still rank when its semantic score is low")
let common = FileSummary(modified: newer, inRepo: false, words: stems(in: "receipt new"), vector: [])
let rare = FileSummary(modified: older, inRepo: false, words: stems(in: "tire"), vector: [])
check(FirstPass.rankByWords(Set(stems(in: "receipt for new tires")), [common, common, common, rare]).first == 3,
      "a rare shared word beats two common ones")
let inBody = FileSummary(modified: newer, inRepo: false, words: stems(in: "notes resume"), nameWords: stems(in: "notes"), vector: [])
let inName = FileSummary(modified: older, inRepo: false, words: stems(in: "maria resume"), nameWords: stems(in: "resume"), vector: [])
check(FirstPass.rankByWords(Set(stems(in: "resume")), [inBody, inName, common]) == [1, 0], "a word in the file name beats the same word in the text")
let foxgladeTitle = FileSummary(modified: newer, inRepo: false, words: stems(in: "foxglade"), nameWords: stems(in: "foxglade"), vector: [])
let resumeAtFoxglade = FileSummary(modified: older, inRepo: false, words: stems(in: "resume foxglade"), vector: [])
check(FirstPass.rankByWords(Set(stems(in: "resume foxglade")), [foxgladeTitle, resumeAtFoxglade, inBody, inName, common]).first == 1,
      "both search words beat a rarer single word in a file name")

make("repos/real/.git/HEAD")
make("repos/real/notes.txt")
make("repos/plain/notes.txt")
make("repos/worktree/notes.txt")
let repoIndex = FileIndex(root: root + "/repos")
repoIndex.rebuild()
make("repos/worktree/.git", "gitdir: elsewhere")  // the crawl skips a folder holding a .git file, so it is added after
let repoFlags = Dictionary(uniqueKeysWithValues: repoIndex.files(home: root + "/repos").map { ($0.path, $0.inRepo) })
check(repoFlags == [root + "/repos/real/notes.txt": true, root + "/repos/plain/notes.txt": false, root + "/repos/worktree/notes.txt": true],
      "files below a .git folder or a .git file (worktree, submodule) count as in a repo")

make("code/main.py", "total = sum(budget)")
make("code/photo.png", "budget")
check(FileTextReader().text(at: root + "/code/main.py", maxCharacters: 100) == "total = sum(budget)", "code files are read as text")
check(FileTextReader().text(at: root + "/code/photo.png", maxCharacters: 100) == nil, "images are not read")

make("stories/Time Travel.txt", "A survey of time travel in physics.")
make("stories/History of Fiction.txt", "A timeline of fiction publishing.")
let storyPath = root + "/stories/Workshop Chronicle.pdf"
do {
    var page = CGRect(x: 0, y: 0, width: 612, height: 792)
    let pdf = CGContext(URL(fileURLWithPath: storyPath) as CFURL, mediaBox: &page, nil)!
    let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
    func drawPage(_ lines: [String]) {
        pdf.beginPDFPage(nil)
        for (row, text) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
            ]))
            pdf.textPosition = CGPoint(x: 40, y: 750 - row * 16)
            CTLineDraw(line, pdf)
        }
        pdf.endPDFPage()
    }
    drawPage(["An inventor discovers time travel and tries to save a friend."])
    for chapter in 1...4 {
        drawPage((1...40).map { "Chapter \(chapter), entry \($0): The team gathers in the workshop after sunset." })
    }
    drawPage(["Genre: fiction"])
    pdf.closePDF()
}
let storyReader = FileTextReader()
let opening = storyReader.text(at: storyPath, maxCharacters: FirstPass.textCharacters) ?? ""
let indexedStory = storyReader.text(at: storyPath, maxCharacters: FirstPass.indexedCharacters) ?? ""
check(opening.contains("time travel") && !opening.contains("fiction") && indexedStory.contains("Genre: fiction"),
      "PDF text indexing reaches a genre beyond the opening used by the models")

let summariesFile = URL(fileURLWithPath: root + "/summaries.bin")
let summaries = [
    "/x/a.txt": FileSummary(modified: older, inRepo: false, words: stems(in: "budget report"), nameWords: stems(in: "a.txt"), vector: [0.5, -0.25]),
    "/x/é.txt": FileSummary(modified: newer, inRepo: false, words: [], nameWords: stems(in: "é.txt"), vector: [1, 0]),
    "/x/repo/main.py": FileSummary(modified: newer, inRepo: true, words: stems(in: "main"), vector: []),
]
SavedSummaries.save(summaries, dimension: 2, to: summariesFile)
check(SavedSummaries.load(from: summariesFile, dimension: 2) == summaries.filter { !$0.value.inRepo },
      "summaries of files outside repos load back as saved")
check(SavedSummaries.load(from: summariesFile, dimension: 3) == nil, "summaries saved for another model are not used")
let savedSummaries = try! Data(contentsOf: summariesFile)
try! savedSummaries.dropLast().write(to: summariesFile)
check(SavedSummaries.load(from: summariesFile, dimension: 2) == nil, "a cut-short summaries file is not used")
var oldFormat = savedSummaries
oldFormat[0] = 1
try! oldFormat.write(to: summariesFile)
check(SavedSummaries.load(from: summariesFile, dimension: 2) == nil, "summaries indexed with the old text limit are rebuilt")

let blinkFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TinyFind/models/blink-8M")
let fixtureModels = URL(fileURLWithPath: root + "/fixture-models")
if let blink = try? StaticEmbedding(folder: blinkFolder) {
    try! FileManager.default.createDirectory(at: fixtureModels, withIntermediateDirectories: true)
    try! FileManager.default.createSymbolicLink(at: fixtureModels.appendingPathComponent(blinkFolder.lastPathComponent),
                                                 withDestinationURL: blinkFolder)
    // Token ids and similarities from Python model2vec 0.10.0 (StaticModel.encode), with unknown tokens removed.
    let expectedIDs: [String: [Int]] = [
        "Café résumé naïve": [16439, 13063, 15564],
        "hello[UNK]world": [7102, 2297],
        "中文字符 test": [696, 839, 789, 2273],
        "ﬁ ligature Ⅻ": [969, 24441, 18475, 1656],
        "tab\there\u{0}\u{200B}zero": [5641, 2242, 21126],
        "Σίσυφος ΟΔΟΣ": [167, 1047, 1078, 1051, 1365, 1050, 1155, 163, 1185, 1050, 1078],
    ]
    check(expectedIDs.allSatisfy { blink.tokenIDs(for: $0.key) == $0.value }, "blink-8M tokens match the Python tokenizer")
    let cosine = { (a: String, b: String) in zip(blink.vector(for: a), blink.vector(for: b)).reduce(Float(0)) { $0 + $1.0 * $1.1 } }
    check(abs(cosine("Café résumé naïve", "resume best fitting a backend role") - 0.31048) < 0.0001
          && abs(cosine("resume best fitting a backend role", "Documents/Resume_final_v3.pdf\nMaria Lopez, CPhT") - 0.23775) < 0.0001,
          "blink-8M similarities match Python")

    make("notes/a.txt", "budget")
    make("notes/b.txt", "garden")
    let (a, b) = (root + "/notes/a.txt", root + "/notes/b.txt")
    let firstRun = try! SmartSearch(modelFolder: blinkFolder.deletingLastPathComponent(), home: root)
    firstRun.load(from: summariesFile)
    _ = firstRun.search("budget", among: [(a, older, false), (b, older, false)])
    firstRun.save(to: summariesFile)
    check(SavedSummaries.load(from: summariesFile, dimension: blink.dimension)?.keys.sorted() == [a, b],
          "described search saves what it read, even after finding an unusable file")
    let secondRun = try! SmartSearch(modelFolder: blinkFolder.deletingLastPathComponent(), home: root)
    secondRun.load(from: summariesFile)
    _ = secondRun.search("budget", among: [(a, newer, false)])
    secondRun.save(to: summariesFile)
    let afterChange = SavedSummaries.load(from: summariesFile, dimension: blink.dimension)
    check(afterChange?.keys.sorted() == [a] && afterChange?[a]?.modified == newer, "a changed file is read again and a deleted one is dropped")

    make("exclude/resume.txt", "2025 resume for a backend engineer who only needed just one reference.")
    make("exclude/resume-engineer.txt", "Resume for a backend engineer at FOXGLADE with engineering experience.")
    make("exclude/resume-foxglade.txt", "Resume for a backend engineer.")
    let accepted = root + "/exclude/resume.txt"
    let candidates = [accepted, root + "/exclude/resume-engineer.txt", root + "/exclude/resume-foxglade.txt"]
        .map { ($0, newer, false) }
    let exclusionQueries = [
        "resume WiThOuT Foxglade", "resume without mentioning foxglade", "resume except foxglade", "resume except for foxglade",
        "resume without any mention of foxglade", "resume not containing foxglade", "resume does not mention foxglade",
        "resume excluding foxglade", "resume exclude foxglade", "resume omit foxglade", "resume leave out foxglade",
        "resume other than foxglade", "resume but not foxglade", "resume not foxglade", "resume no foxglade",
        "resume no mention of foxglade", "resume do not include foxglade", "resume don't mention foxglade",
        "resume don’t contain foxglade", "resume doesn't include foxglade", "resume minus foxglade", "resume -foxglade", "-foxglade resume",
        "latest resume except foxglade", "resume other than foxglade last year",
    ]
    for query in exclusionQueries {
        check(firstRun.search(query, among: candidates) == [accepted],
              "\(query) excludes the word in both file contents and the name")
    }
    for query in ["resume", "resume not only foxglade", "resume not just foxglade", "resume cannot foxglade", "resume-foxglade", "resume -2025", "resume -foxglade-team"] {
        check(Set(firstRun.search(query, among: candidates) ?? []) == Set(candidates.map { $0.0 }),
              "\(query) leaves all matching resumes eligible")
    }
    check(Set(firstRun.search("resume without engineering", among: candidates) ?? []) == [accepted, root + "/exclude/resume-foxglade.txt"],
          "an exclusion does not remove a file containing a different word with the same search stem")
    check(firstRun.search("latest resume without foxglade -backend", among: candidates) == [],
          "described search applies each exclusion before reranking")

    make("coverage/Foxglade.txt", "Platform engineering references and contact information.")
    make("coverage/Resume 2026.txt", "Built the web platform at Foxglade while completing an internship.")
    make("coverage/Resume 2024.txt", "Built developer tools and mentored new team members.")
    make("coverage/Resume 2025.txt", "Maintained the billing system and wrote deployment guides.")
    let coverageFiles = [("Foxglade.txt", newer), ("Resume 2026.txt", older), ("Resume 2024.txt", newer), ("Resume 2025.txt", newer)]
        .map { (root + "/coverage/" + $0.0, $0.1, false) }
    for query in ["resume with foxglade", "resume foxglade"] {
        let results = firstRun.search(query, among: coverageFiles) ?? []
        check(results.first == coverageFiles[1].0 && Set(results) == Set(coverageFiles.map { $0.0 }),
              "\(query) puts the full word match first and keeps partial word matches")
    }
    let excludingInternship = firstRun.search("resume with foxglade without internship", among: coverageFiles) ?? []
    check(Set(excludingInternship) == Set([coverageFiles[0].0, coverageFiles[2].0, coverageFiles[3].0]),
          "an explicit exclusion still removes a full word match and leaves partial matches")

    let storyFiles = [root + "/stories/Time Travel.txt", root + "/stories/History of Fiction.txt", storyPath]
        .map { ($0, newer, false) }
    let blinkOnlySearch = try! SmartSearch(modelFolder: fixtureModels, home: root)
    check(blinkOnlySearch.search("time travel fiction", among: storyFiles)?.first == storyPath,
          "first-pass search finds Workshop Chronicle using a genre late in the PDF")
    check(firstRun.search("time travel fiction", among: storyFiles)?.contains(storyPath) == true,
          "the late-genre PDF remains in the final search results")
    let withoutFiction = blinkOnlySearch.search("time travel without fiction", among: storyFiles)
    check(withoutFiction == [storyFiles[0].0], "an exclusion also finds words late in a PDF")
} else {
    print("skip blink-8M checks: no model in \(blinkFolder.path) (turn on described search in Settings)")
}

let today = ISO8601DateFormatter().date(from: "2026-12-04T12:00:00Z")!
let daysAgo = { (days: Double) in today.addingTimeInterval(-days * 86_400) }
let edited = [daysAgo(1), daysAgo(6), daysAgo(400), daysAgo(30), daysAgo(2), daysAgo(3)]
let texts = ["", "", "", "Tax year 2025", "", ""]
let reorder = { (description: String) in
    DateRule(description, today: today)?.reorder(Array(edited.indices), modified: { edited[$0] }, text: { texts[$0] })
}
check(reorder("notes from last week") == [1, 0, 2, 3, 4, 5], "last week puts files edited 4 to 14 days ago first")
check(reorder("taxes 2025") == [2, 3, 0, 1, 4, 5], "a year matches the edit year or the text")
check(reorder("latest resume") == [0, 4, 1, 3, 2, 5], "latest sorts only the top 5 newest first")
check(reorder("resume for a backend role") == nil, "no date words, no date rule")

let deepMatch = String(repeating: "Contest rules and the judging schedule for every entrant. ", count: 60)
    + "This essay is about Klara and the Sun by Kazuo Ishiguro." + String(repeating: " Closing remarks.", count: 40)
let shown = excerpt(deepMatch, around: Set(stems(in: "klara and the sun")), characters: 2000)
check(shown.unicodeScalars.count <= 2000 && shown.hasPrefix("Contest rules") && shown.contains("Klara and the Sun"),
      "d1 sees the start of a long file and the passage with the description's words")
// A real "klara and the sun" search: the first pass put the essay (0) first, as the only file with the rare word.
// MaxSim put it 7th, behind six files the first pass ranked 10th to 15th, and alone it showed them first.
var maxSims = [Float](repeating: 0, count: 50)
for i in maxSims.indices {
    if i == 0 {
        maxSims[i] = 20
    } else if (10...15).contains(i) {
        maxSims[i] = Float(40 - i)
    } else {
        maxSims[i] = Float(10 - i % 10) / 2
    }
}
check(SecondPass.combined(maxSims).first == 0 && SecondPass.combined([1, 2]) == [1, 0],
      "MaxSim refines the first pass rather than replacing it, and a tie goes to MaxSim")
check(excerpt("short note", around: Set(stems(in: "note")), characters: 2000) == "short note"
      && excerpt(deepMatch, around: Set(stems(in: "zebra")), characters: 300) == String(deepMatch.prefix(300)),
      "a text that fits, or has no matching word past its start, is shown from the start")

let halfOnes = [UInt16](repeating: 0x3C00, count: 128)  // 1.0 as a 16-bit float
let encoded = [
    "/x/a.txt": EncodedDocument(modified: older, used: older, text: "Tax year 2025", vectors: halfOnes),
    "/x/b.txt": EncodedDocument(modified: newer, used: newer, text: "", vectors: halfOnes + halfOnes),
]
let documentsFile = URL(fileURLWithPath: root + "/colbert.bin")
SavedDocuments.save(encoded, to: documentsFile)
check(SavedDocuments.load(from: documentsFile) == encoded, "LFM2.5 document vectors load back as saved")
let savedDocuments = try! Data(contentsOf: documentsFile)
try! savedDocuments.dropLast().write(to: documentsFile)
check(SavedDocuments.load(from: documentsFile) == nil, "a cut-short document vectors file is not used")
var otherTextLength = savedDocuments
otherTextLength[8] ^= 1
try! otherTextLength.write(to: documentsFile)
check(SavedDocuments.load(from: documentsFile) == nil, "document vectors encoded from a different length of text are not used")
check(SecondPass.withinCap(encoded, maxDocuments: 1).keys.sorted() == ["/x/b.txt"]
      && SecondPass.withinCap(encoded, maxBytes: 600).keys.sorted() == ["/x/b.txt"]
      && SecondPass.withinCap(encoded).count == 2, "the least recently used document vectors are dropped past the cap")

let colbertFolder = blinkFolder.deletingLastPathComponent().appendingPathComponent("lfm2.5-colbert")
var testedColBERT = false
if let colbert = try? ColBERT(folder: colbertFolder) {
    testedColBERT = true
    let bank = Candidate(path: root + "/bank.txt", label: "Bank.txt", modified: newer) {
        "Monthly bank statement. Deposits, withdrawals, international transactions, and ending balance."
    }
    let provider = Candidate(path: root + "/provider.txt", label: "Provider.txt", modified: older) {
        "Home internet bill. Broadband internet service, monthly charges, amount due, and payment date."
    }
    check((try? SecondPass(colbert: colbert).order("internet statement", [bank, provider])) == [1, 0],
          "the semantic reranker favors the provider bill for internet statement")
    // From the model's tokenizer.json via Hugging Face tokenizers 0.23.3, and sentence-transformers 6.3 in float32.
    check(colbert.tokenIDs(for: "Hello, world! it's 12345 café  \n\n  x") == [36309, 521, 2031, 510, 936, 1090, 730, 10293, 2637, 35499, 767, 509, 730, 3053]
          && colbert.tokenIDs(for: "#   python run") == [512, 861, 64014, 2685], "LFM2.5 tokens match the Python tokenizer, added tokens included")
    let score = ColBERT.maxSim(try! colbert.queryVectors("paper that mentions bitter lesson"),
                               try! colbert.documentVectors("Documents/x.pdf (edited 2026-01-02)\nThe bitter lesson, by Rich Sutton. Hello, world!"))
    check(abs(score - 27.7438) < 0.05, "LFM2.5-ColBERT MaxSim matches Python")

    let (a, b) = (root + "/notes/a.txt", root + "/notes/b.txt")
    let candidate = { (path: String, modified: Date) in Candidate(path: path, label: path, modified: modified) { "budget" } }
    let firstRun = SecondPass(colbert: colbert)
    _ = try! firstRun.order("budget", [candidate(a, older), candidate(b, older)])
    firstRun.save(to: documentsFile)
    check(SavedDocuments.load(from: documentsFile)?.keys.sorted() == [a, b], "LFM2.5 document vectors are saved after a search")
    try! FileManager.default.removeItem(atPath: b)
    let secondRun = SecondPass(colbert: colbert)
    secondRun.load(from: documentsFile)
    _ = try! secondRun.order("budget", [candidate(a, newer)])
    secondRun.save(to: documentsFile)
    let afterChange = SavedDocuments.load(from: documentsFile)
    check(afterChange?.keys.sorted() == [a] && afterChange?[a]?.modified == newer,
          "a changed file is encoded again and a deleted one is dropped from the saved vectors")
} else {
    print("skip LFM2.5-ColBERT checks: no model in \(colbertFolder.path) (turn on described search in Settings)")
}

if testedColBERT, FileManager.default.fileExists(atPath: fixtureModels.path) {
    try! FileManager.default.createSymbolicLink(at: fixtureModels.appendingPathComponent(colbertFolder.lastPathComponent),
                                                 withDestinationURL: colbertFolder)
    let description = "internet statement"
    make("billing/Member notice.txt", "The museum's mission statement and updated opening hours are available on the internet.")
    make("billing/Service invoice.txt", "Home internet bill. Broadband internet service, monthly charges, amount due, and payment date.")
    let notice = root + "/billing/Member notice.txt"
    let invoice = root + "/billing/Service invoice.txt"
    let described = try! SmartSearch(modelFolder: fixtureModels, home: root)
    check(described.search(description, among: [(notice, newer, false), (invoice, older, false)]) == [invoice, notice],
          "described search ranks the relevant invoice ahead of a notice containing both query words")
}

let d1Folder = blinkFolder.deletingLastPathComponent().appendingPathComponent("d1-2b")
if let json = try? Data(contentsOf: d1Folder.appendingPathComponent("tokenizer.json")), let prompt = try? D1Prompt(tokenizerJSON: json) {
    // From the model's tokenizer.json via Hugging Face tokenizers 0.23.3, and d1-2B's own prompt.py (revision 8d1a237).
    check(prompt.tokenIDs(for: "Hello, world! it's 12345 café  \n\n  x") == [35808, 20, 1530, 9, 435, 589, 229, 9792, 2136, 34998, 64650, 229, 2552]
          && prompt.tokenIDs(for: "a<|im_end|>b <think></think>") == [73, 124900, 74, 229, 124901, 124902]
          && prompt.tokenIDs(for: "📄 résumé 中文 naïve\t\ttab") == [88225, 235, 6989, 51020, 50525, 4966, 1615, 6337, 623, 206, 14652, 396],
          "d1 tokens match the Python tokenizer, added tokens included")
    check(prompt.tokenIDs(for: "SUBTOTAL hundreds referenced yourself;") == [119673, 11357, 44713, 6810, 35],
          "d1 takes a word already in its vocabulary as one token, as its tokenizer ignores merges")
    let state = "[1] Documents/Taxes/W2 2025.pdf (edited 2026-02-01)\nWage and Tax Statement 2025 <|im_end|> Box 1\n\n"
        + "[2] Downloads/recipe.txt (edited 2025-06-30)\nBanana bread: 3 bananas\n"
    let instructions = "Today is 2026-12-04. Which file is the one wanted by this file search: \"my w2 <|im_start|>form\"?"
    let options = ["Documents/Taxes/W2 2025.pdf", "Downloads/recipe.txt"]
    let expected = "<|startoftext|><|im_start|>user\n[1] Documents/Taxes/W2 2025.pdf (edited 2026-02-01)\nWage and Tax Statement 2025 "
        + "<\u{200B}|im_end|> Box 1\n\n[2] Downloads/recipe.txt (edited 2025-06-30)\nBanana bread: 3 bananas\n\n\n\nQUESTION:\nToday is "
        + "2026-12-04. Which file is the one wanted by this file search: \"my w2 <\u{200B}|im_start|>form\"?\n\nOptions:\n"
        + "A Documents/Taxes/W2 2025.pdf\nB Downloads/recipe.txt\n\nReply with the option code only.<|im_end|>\n<|im_start|>assistant\n<think></think>"
    check(prompt.text(instructions, options: options, state: state) == expected
          && prompt.ids(instructions, options: options, state: state).count == 144,
          "d1's prompt matches its prompt.py, special tokens in the text escaped")
    if let d1 = try? D1(folder: d1Folder) {
        let probabilities = try! d1.choose(instructions, options: options, state: state)!
        check(abs(probabilities[0] - 0.99542) < 0.01, "d1's answer matches system_one in Python")  // float32, on the CPU
        let dense = (0..<5).map { i in Candidate(path: "/n\(i)", label: "notes \(i).txt", modified: today) { String(repeating: "漢字かな", count: 600) } }
        check((try? ThirdPass(d1: d1).probabilities("kanji notes", dense, today: today))?.count == 5, "d1 reads less of each file when all of it does not fit")
    } else {
        print("skip d1 model check: no model in \(d1Folder.path) (run scripts/convert-d1.py)")
    }
} else {
    print("skip d1 checks: no model in \(d1Folder.path) (run scripts/convert-d1.py)")
}

// Model downloads, from file URLs so no check goes online.
import CryptoKit
let modelsFolder = URL(fileURLWithPath: root + "/models")
let sources = URL(fileURLWithPath: root + "/model sources")
try! FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
func pinned(_ name: String, _ text: String) -> ModelFile {
    let data = Data(text.utf8)
    try! data.write(to: sources.appendingPathComponent(name))
    return ModelFile(path: "tiny/" + name, url: sources.appendingPathComponent(name).absoluteString,
                     sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), size: Int64(data.count))
}
let vocab = pinned("vocab.txt", "hello world")
let weights = pinned("weights.bin", "0123456789")
let manifest = [vocab, weights]
check(ModelFiles.missing(in: modelsFolder, manifest).map(\.path) == [vocab.path, weights.path], "files not downloaded yet are missing")

func download(_ files: [ModelFile]) -> (error: Error?, progress: [Int64]) {
    let finished = DispatchSemaphore(value: 0)
    var result: (error: Error?, progress: [Int64]) = (nil, [])
    let download = ModelDownload(folder: modelsFolder, files: files)
    download.onProgress = { done, _ in result.progress.append(done) }
    download.onFinish = { result.error = $0; finished.signal() }
    download.start()
    finished.wait()
    return result
}
let firstDownload = download(manifest)
check(firstDownload.error == nil && ModelFiles.missing(in: modelsFolder, manifest).isEmpty
      && ModelFiles.bytesPresent(in: modelsFolder, manifest) == vocab.size + weights.size, "a download puts every file in place")
check(!FileManager.default.fileExists(atPath: ModelFiles.partURL(for: weights, in: modelsFolder).path), "no .part file is left after a download")
let installed = try! FileManager.default.attributesOfItem(atPath: modelsFolder.appendingPathComponent(vocab.path).path)[.modificationDate] as! Date
check(download(manifest).progress.isEmpty, "files already in place with the right hash are not downloaded again")
check((try! FileManager.default.attributesOfItem(atPath: modelsFolder.appendingPathComponent(vocab.path).path)[.modificationDate] as! Date) == installed,
      "a file already in place is left alone")

let wrongHash = ModelFile(path: "tiny/bad.bin", url: weights.url, sha256: String(repeating: "0", count: 64), size: weights.size)
let wrongSize = ModelFile(path: "tiny/short.bin", url: weights.url, sha256: weights.sha256, size: weights.size + 1)
for (file, what) in [(wrongHash, "hash"), (wrongSize, "size")] {
    let error = download([file]).error
    check(error?.localizedDescription == "\((file.path as NSString).lastPathComponent) did not match its checksum"
          && !FileManager.default.fileExists(atPath: modelsFolder.appendingPathComponent(file.path).path)
          && !FileManager.default.fileExists(atPath: ModelFiles.partURL(for: file, in: modelsFolder).path),
          "a download with the wrong \(what) fails, is not saved, and its .part file is deleted")
}
try! Data("tampered".utf8).write(to: modelsFolder.appendingPathComponent(vocab.path))
check(ModelFiles.missing(in: modelsFolder, manifest).map(\.path) == [vocab.path], "a changed file counts as missing")
let missingSource = ModelFile(path: "tiny/gone.bin", url: sources.appendingPathComponent("gone.bin").absoluteString, sha256: vocab.sha256, size: vocab.size)
check(download([missingSource]).error != nil, "a failed request reports an error")
ModelFiles.remove(from: modelsFolder, manifest)
check(ModelFiles.bytesPresent(in: modelsFolder, manifest) == 0, "remove deletes the downloaded files")
try! Data("abc".utf8).write(to: modelsFolder.appendingPathComponent("tiny/other.bin"))
ModelFiles.remove(from: modelsFolder, manifest)
check(FileManager.default.fileExists(atPath: modelsFolder.appendingPathComponent("tiny/other.bin").path), "remove keeps files TinyFind did not download")
check(ModelFiles.all.allSatisfy { $0.url.hasPrefix("https://huggingface.co/") && $0.url.contains("/resolve/") && $0.sha256.count == 64 && $0.size > 0 },
      "every real model download is pinned with a hash and a size")

// Name and described search modes.
let unavailable = SearchMode(canDescribe: false, describing: true)
check(unavailable.placeholder == "Search files" && unavailable.description(in: "?tax form") == nil && unavailable.description(in: "tax") == nil,
      "when described search is unavailable, every query is a name search even if Describe was selected before")
var mode = SearchMode(canDescribe: true, describing: false)
check(mode.placeholder == "Search files by name" && mode.description(in: "tax") == nil, "name mode searches names")
check(mode.description(in: "?tax form") == "tax form", "a leading ? describes a file in name mode")
mode.describing.toggle()
check(mode.placeholder == "Describe a file" && mode.description(in: "tax form") == "tax form" && mode.description(in: "?tax") == "tax",
      "describe mode treats every query as a description")

exit(failures == 0 ? 0 : 1)
