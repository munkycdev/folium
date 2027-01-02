"""Static limits on what each part of the tree may depend on or call.

  python3 -B guard/boundaries.py [--tree DIR]     check a tree
  python3 -B guard/boundaries.py --self-test      prove each rule can fail

These are fast tripwires. The compiler enforces the strongest one: core crates
are no_std, so they have no file, network or process API to call.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import itertools
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SKIP = {"target", ".build", ".git", ".swiftpm", "design", "DerivedData"}

RUST = re.compile(
    r"\b(remove_file|remove_dir(_all)?|hard_link|set_len|set_permissions|unlink(at)?|renameat2?|renamex_np|renameatx_np|RENAME_[A-Z]+|"
    r"ftruncate|O_TRUNC|f?chmod(at)?|f?chown(at)?|utimensat|futimens|f?setxattr|f?removexattr|copy_file_range|sendfile|fallocate)\b|\bfs::(rename|write|copy)\b|\bFile::(create|options)\b|"
    r"\.truncate\(true\)|\bunsafe\b(?!_code)")
SWIFT = re.compile(
    r"\b(removeItem|trashItem|moveItem|replaceItem\w*|copyItem|unlink(at)?|rmdir|rename(at)?|renamex_np|renameatx_np|setResourceValues?|truncate\w*|recycle|"
    r"createFile|forWriting(To|AtPath)|forUpdating(AtPath)?|setAttributes|f?l?chmod(at)?|f?l?chown(at)?|l?f?utimes|utimensat|futimens|f?setxattr|f?removexattr|l?chflags|PHPhotoLibrary|deleteAssets|deleteAllAssets)\b|"
    r"\.write\(to")
# What makes a new file. In Rust that is a power of the files below and of no other. The first of them keeps
# finished edits beside the catalog. The second makes exports in a folder that Dave picked (ADR 026), and
# boundaries.json keeps its content. The others are tests, which make their folders themselves.
RUST_NEW = re.compile(r"\bFile\s*::\s*create_new\b|\bcreate_new\s*\(\s*true|\bcreate_dir(_all)?\b|\bDirBuilder\b|"
    # Another name for these would hide the rest.
    r"\bFile\s+as\b|\bself\s+as\b|\btype\s+\w+\s*=[^;\n]*\bFile\s*;|\bfs(\s*::\s*self)?\s+as\b|\bVACUUM\s+INTO\b|"
    # The same in the system's way.
    r"\b(mkdirat|linkat|symlinkat|mknodat|mkfifoat|f?clonefile(at)?|f?copyfile)\b|\bOFlags\s*::\s*(CREATE|CREAT|WRONLY|RDWR|TRUNC|APPEND|EXCL|TMPFILE)\b|"
    r"\bO_(CREAT|WRONLY|RDWR|APPEND)\b")
EXPORTER = "crates/folium-export/src/lib.rs"
# The only place that opens real photos: those of a read-only disk image (ADR 024), and those of a folder that somebody
# picked and that macOS lets Folium only read (ADR 028). boundaries.json keeps the content of both files.
READER = "crates/folium-reader/src/lib.rs"
FOLDER = "crates/folium-reader/src/folder.rs"
# What opens a file to read it. In the product only the files below do so. The catalog reads its own finished pictures,
# and the exporter reads back what it has just made.
RUST_READ = re.compile(r"\bFile\s*(>\s*)?::\s*open\b|\bfs\s*::\s*(read|read_to_string|read_dir|read_link)\b|\b(openat2?|rustix)\b|"
    r"\bfs\s*::\s*\*|\bfs\s*::\s*\{[^;]*\b(read|read_to_string|read_dir)\b|\bOpenOptions\b|(\.|\bPath\s*(>\s*)?::)\s*read_(dir|link)\b")
# Files that hold only tests, which are not in the product.
TESTS = re.compile(r"^crates/[\w-]+/(tests/\w+|src/(\w+_)?tests)\.rs$")
OPENERS = {
    READER: {"File::open", "openat", "rustix"},
    FOLDER: {"openat", "rustix"},
    EXPORTER: {"File::open"},
    "crates/folium-catalog/src/renditions.rs": {"File::open", "fs::read"},
    "crates/folium-ffi/src/first_look.rs": {"fs::read_dir"},
    # The copies of the catalog that Folium has made itself.
    "crates/folium-catalog/src/recovery.rs": {"fs::read_dir"},
}
MAKERS = {
    "crates/folium-catalog/src/renditions.rs": {"File::create_new", "create_dir"},
    "crates/folium-catalog/src/recovery.rs": {"VACUUMINTO"},
    EXPORTER: {"File::create_new"},
    "crates/folium-ffi/src/first_look_tests.rs": {"create_dir"},
    "crates/folium-ffi/src/own_tests.rs": {"File::create_new"},
    # The place where Folium keeps its catalog, never the folder that it reads.
    "crates/folium-ffi/src/own.rs": {"create_dir_all"},
    "crates/folium-reader/src/folder_tests.rs": {"File::create_new", "create_dir", "create_dir_all"},
    "crates/folium-reader/src/tests.rs": {"File::create_new", "create_dir", "create_dir_all", "mknodat"},
    "crates/folium-catalog/src/tests.rs": {"File::create_new", "VACUUMINTO"},
    "crates/folium-catalog/src/edits_tests.rs": {"File::create_new", "create_dir", "create_dir_all"},
    "crates/folium-export/src/tests.rs": {"File::create_new", "create_dir", "create_dir_all"},
}
# The app makes no file at all. It hands bytes to the engine.
SWIFT_NEW = re.compile(
    r"\b(freopen|fopen|creat|mkdir(at)?|mkd?temp|mkstemps?|mkfifo|mknod|clonefile(at)?|f?copyfile|symlink(at)?|linkat|O_(CREAT|WRONLY|RDWR|APPEND)|"
    r"OutputStream|NSOutputStream|FileWrapper|create(Directory|SymbolicLink)|linkItem|fileExporter|fileMover|NSSavePanel|"
    r"FileDocument|ReferenceFileDocument|DocumentGroup|NSDocument\w*|NSFilePromise\w*|FileRepresentation|"
    r"CG(ImageDestination|DataConsumer|PDFContext)CreateWithURL|AVAsset(Writer|ExportSession)\w*|AVCapture\w+|AVAudio(File|Recorder)|"
    r"archiveRootObject|savingURL|toFileAtPath)\b|\bCG(DataConsumer|Context)\s*\(\s*url\s*:|\b(FileManager|NSData|NSString)\b[^\n;]*\btoFile\b")
# A test keeps its catalog in a folder of its own, among the temporary files.
SWIFT_MAKERS = {"apps/macos/Tests/FoliumKitTests/LibraryModelTests.swift": "createDirectory"}
# The one file of the app that makes a new file, in a program of its own, and only where somebody has just picked a place in the
# window of macOS (Dave, 2 January 2027, "from now on, one file at a time", ADR 039). Its content is kept in boundaries.json.
SAVING = "apps/macos/Sources/FoliumSave/main.swift"
SAVES = {"NSSavePanel", "O_CREAT", "O_WRONLY"}
# The one file that may use what macOS has for finding faces and for telling people apart (Dave, 2 January 2027, "from now on",
# ADR 045), in a program of its own. macOS takes only files for that, so this program writes each small picture into its own
# temporary folder and takes that one file away again. It has no right to anything else. Its content is kept in boundaries.json.
FINDING = "apps/macos/Sources/FoliumFaces/main.swift"
FINDS = {"unlink", "setResourceValues", ".write(to", "createDirectory"}
# The two places that may start a program, the one that develops photos, and only in its sandbox (ADR 021 and 028).
# `guard/helper.py` tries the first. The second is the service in the installed app, which macOS closes off itself.
STARTERS = ("apps/macos/Sources/FoliumKit/Darkroom.swift", "apps/macos/Sources/FoliumDevelop/main.swift")
# Only these talk to another program: Folium to its five services and the part with the map, and each of those to Folium.
LINKED = ("apps/macos/Sources/FoliumKit/Worker.swift", "apps/macos/Sources/FoliumDevelop/main.swift",
          "apps/macos/Sources/FoliumKit/MapLink.swift", "apps/macos/Sources/FoliumMap/main.swift",
          "apps/macos/Sources/FoliumApp/ReliefHost.swift", "apps/macos/Sources/FoliumRelief/Relief.swift",
          "apps/macos/Sources/FoliumKit/SiteLink.swift", "apps/macos/Sources/FoliumSend/main.swift",
          "apps/macos/Sources/FoliumKit/SaveLink.swift", SAVING, "apps/macos/Sources/FoliumKit/FaceFinder.swift", FINDING)
LINK = re.compile(r"\b(NSXPC\w+|xpc_\w+|NSMachPort|CFMessagePort\w*|NSAppleEvent\w*|DistributedNotificationCenter)\b")
# The one place where the installed app gets a folder of somebody's photos: the dialog of macOS, and what macOS remembers of it.
# These words are allowed there and nowhere else.
PICKER = "apps/macos/Sources/FoliumApp/FolderAccess.swift"
PICKS = ("URL(resolvingBookmarkData:", "NSWorkspace.shared.notificationCenter", "NSWorkspace.willUnmountNotification", "NSWorkspace.volumeURLUserInfoKey")
# A folder that comes in another way comes with the right to change it.
HANDED = re.compile(r"\b(bookmarkData|resolvingBookmarkData|startAccessingSecurityScopedResource|onOpenURL|registerForDraggedTypes|NSFilenamesPboardType|"
    r"handlesExternalEvents|fileImporter)\b|\.fileURL\b")
# What macOS lets the installed app do, and the programs inside of it. Everything else is refused, also by a fault.
# Dave said yes to the online map in the installed app on 29 December 2026. The program that asks for it has no file.
# On the same day Dave said yes to a web view that draws the map with relief, in a program of its own that sees no photo
# (ADR 033). macOS runs no web view without the right to go online, so that program has it, and `PAGE` keeps it from using it.
# And on that day to a part that sends the albums that somebody approved to folium.munkyc.dev, "from now on" (ADR 030). It
# has no file either. On 2 January 2027 Dave said yes to a part that saves an export where somebody has just picked a place. It
# is the only one that may write outside of its own place, and only there (ADR 039).
BUNDLE = "apps/macos/Bundle/"
RIGHTS = {
    "Folium.entitlements": {"com.apple.security.app-sandbox", "com.apple.security.files.user-selected.read-only", "com.apple.security.files.bookmarks.app-scope"},
    "Service.entitlements": {"com.apple.security.app-sandbox"},
    "Helper.entitlements": {"com.apple.security.app-sandbox", "com.apple.security.inherit"},
    "Map.entitlements": {"com.apple.security.app-sandbox", "com.apple.security.network.client"},
    "Send.entitlements": {"com.apple.security.app-sandbox", "com.apple.security.network.client"},
    "Save.entitlements": {"com.apple.security.app-sandbox", "com.apple.security.files.user-selected.read-write"},
    "Relief.entitlements": {"com.apple.security.app-sandbox", "com.apple.security.network.client"},
}
# Which program is signed with which of them. `tools/bundle.py` takes it from here, and compares what it has signed.
SIGNED = {"FoliumApp": "Folium", "FoliumDevelop": "Service", "folium-develop": "Helper", "FoliumMap": "Map", "FoliumRelief": "Relief",
          "FoliumSend": "Send", "FoliumSave": "Save", "FoliumFaces": "Service"}
# What each program is built from. None but Folium itself may get a part of Folium that knows a photo, so this is kept in
# boundaries.json like the file that goes online.
PARTS = "apps/macos/Package.swift"
# What the app says about itself. It opens no type of document and no address, so that nobody hands it a file.
SAYS = {"CFBundleDevelopmentRegion", "CFBundleExecutable", "CFBundleIconFile", "CFBundleIdentifier", "CFBundleInfoDictionaryVersion", "CFBundleName",
        "CFBundlePackageType", "CFBundleShortVersionString", "CFBundleVersion", "LSApplicationCategoryType", "LSMinimumSystemVersion",
        "NSHighResolutionCapable", "NSHumanReadableCopyright", "XPCService"}
STARTS = re.compile(
    r"\b(Process|posix_spawnp?|NSTask|NSUser\w*Task|NSAppleScript|NSWorkspace|NSRunningApplication|exec[lv]\w*|"
    r"fork)\b|((?<![.\w])|(Darwin|Glibc)\.)(system|popen|dlopen)\s*\(")
# The file that may go online for the map, and only to MapTiler (Dave, 27 December 2026, ADR 025). Its content is
# kept in boundaries.json, so nobody changes it without changing the guard. So is that of its test, which stands in
# for the network.
ONLINE = "apps/macos/Sources/FoliumMapTiler/MapTiler.swift"
ONLINE_TEST = "apps/macos/Tests/FoliumKitTests/MapTilerTests.swift"
# The one file with a web view, and the page in it. The file lets the page ask Folium and nobody else. All of it is kept in
# boundaries.json, also the engine that draws the map, so that nobody brings in another one without a look at the guard.
PAGE = "apps/macos/Sources/FoliumRelief/Relief.swift"
PAGE_PARTS = (".html", ".htm", ".css", ".js", ".mjs", ".cjs", ".wasm")
PAGE_TEST = "apps/macos/Tests/FoliumKitTests/MapPieceTests.swift"
# What can be asked for, and what takes the key out of the answers.
PIECE, STYLE = "apps/macos/Sources/FoliumMapTiler/MapPiece.swift", "apps/macos/Sources/FoliumMapTiler/MapStyle.swift"
# The other part goes to Folium's own site and nowhere else (Dave, 29 December 2026, ADR 030). Beside it is what it can say there.
SITE, SAYINGS = "apps/macos/Sources/FoliumSite/Site.swift", "apps/macos/Sources/FoliumSite/SiteForms.swift"
SITE_TEST = "apps/macos/Tests/FoliumKitTests/SiteTests.swift"
SEALED = (ONLINE, ONLINE_TEST, PIECE, STYLE, PAGE, PAGE_TEST, SITE, SAYINGS, SITE_TEST)
# What only the part with the map may bring in, and what Folium needs to show it. The key for the site is in the security
# chip, and one file makes it.
SPECIAL = {PAGE: ("WebKit", "ExtensionKit", "ExtensionFoundation"), "apps/macos/Sources/FoliumApp/ReliefHost.swift": ("ExtensionKit", "ExtensionFoundation"),
           ONLINE: ("FoundationNetworking",), ONLINE_TEST: ("FoundationNetworking",),
           SITE: ("FoundationNetworking",), SITE_TEST: ("FoundationNetworking",), "apps/macos/Sources/FoliumSite/PublisherKey.swift": ("CryptoKit",)}
# The one file that may show a picture to the AI built into macOS (Dave, 1 January 2027, "from now on", ADR 034), and the one
# that asks macOS whether the Mac is plugged in. The third asks the list of word meanings in macOS how near two words are (Dave,
# 2 January 2027, "from now on", ADR 043). boundaries.json keeps the content of each, and they are looked through like every
# other file as well.
SUGGESTING, PLUG = "apps/macos/Sources/FoliumApp/Suggesting.swift", "apps/macos/Sources/FoliumApp/Plug.swift"
MEANINGS = "apps/macos/Sources/FoliumApp/WordMeanings.swift"
CLOSED = (SUGGESTING, PLUG, MEANINGS, SAVING, FINDING)
SPECIAL.update({SUGGESTING: ("FoundationModels",), PLUG: ("IOKit",), MEANINGS: ("NaturalLanguage",), SAVING: ("CryptoKit",), FINDING: ("MediaIntelligence",)})
# The model of the same framework that runs on Apple's servers. No file may name it, and none is exempt.
CLOUD = re.compile(r"PrivateCloud\w*|private-cloud-compute", re.I)
# These words stand in one file each and nowhere else, not even in a comment or in a folder that is skipped otherwise. So
# no way to write an import can hide one.
NAMED = {"FoundationModels": SUGGESTING, "IOKit": PLUG, "NaturalLanguage": MEANINGS, "MediaIntelligence": FINDING}
# What the framework with the word meanings has for loading, fetching and writing models. No file may name it, and none is exempt.
MODELS = re.compile(r"\b(NLContextualEmbedding\w*|NLModel\w*|NLGazetteer\w*|NLTagger\w*|requestAssets|requestEmbeddingAssets)\b")
# Every other file makes no address but that of a file, and reads from no address but in the places of READERS.
NETWORK = re.compile(
    r"\b(URLSession|URLRequest|URLProtocol|URLComponents|URLConnection|NSURL|NSURL(?!s?ession)\w+|CFURL\w*|CFNetwork\w*|CFHTTP\w*|"
    r"CFSocket\w*|CFStream\w*|CF(Read|Write)Stream\w*|NW[A-Z]\w+|NetService\w*|AsyncImage|WK[A-Z]\w+|WebView|WebPage|MK[A-Z]\w+|"
    r"CL(Geocoder|Location)\w*|CK[A-Z]\w+|MCSession|AVAssetDownload\w*|CFHost\w*|getStreamsToHost\w*|getaddrinfo|gethostby\w+|"
    r"NSUbiquitous\w*|kSecAttrSynchronizable|NSDataDetector|dlsym|_silgen_name|_extern|NSClassFromString|objc_\w+)\b|"
    r"\bURL\s*(\.\s*(init|self)\b|\.\s*ParseStrategy|\((?!\s*(filePath|fileURLWithPath)\s*:|\s*string\s*:\s*\"folium-archive:///))|"
    r"\.init\s*\(\s*(string|dataRepresentation)\s*:|typealias\s+\w+\s*=[^\n;]*\bURL\b|"
    r"((?<![.\w])|(Darwin|Glibc)\.)(socket|sendto|sendmsg|syscall)\s*\(|"
    r"\b(https?|wss?|ftp)://")
READ = re.compile(
    r"\b[A-Z]\w*\s*(\.\s*init\s*)?\(\s*(contentsOf|url)\s*:|\.init\s*\(\s*(contentsOf|url)\s*:|\b(resourceBytes|AV(URL)?Asset|AVPlayer\w*|"
    r"CGImageSourceCreateWithURL|CGDataProviderCreateWithURL|documentType)\b|\bmarkdown\s*:|\.html\b")
READERS = {
    "apps/macos/Sources/FoliumApp/Hand.swift": ("Data(contentsOf:",),
    "apps/macos/Sources/FoliumApp/Poster.swift": ("AVURLAsset(url:", "AVURLAsset"),
    # The names alone. With an address behind them, such as `AVPlayer(url:`, they are refused here too.
    "apps/macos/Sources/FoliumApp/Playing.swift": ("AVPlayer", "AVPlayerItem", "AVPlayerLayer"),
    "apps/macos/Tests/FoliumKitTests/ContractTests.swift": ("Data(contentsOf:",),
}
IMPORT = re.compile(
    r"(?:^|;)[ \t]*(?:(?:@\w+(?:\([^)\n]*\))?|public|package|internal|fileprivate|private)\s+)*"
    r"import\s+(?:(?:struct|class|enum|protocol|func|var|let|typealias)\s+)?(\w+)", re.M)
RUST_NETWORK = re.compile(
    r"\bstd\s*::\s*(net|os::unix::net)\b|\b(Tcp(Stream|Listener)|UdpSocket|Unix(Stream|Listener|Datagram)|ToSocketAddrs)\b")
PACKAGE = re.compile(r"\.(package|binaryTarget|plugin|linkedFramework|linkedLibrary)\s*\(|\bunsafeFlags\b"
    r"(?!\(\[\"-L../../target/debug\", \"-lfolium_ffi\"\]\)\]|\(\[\"-Xlinker\", \"-e\", \"-Xlinker\", \"_NSExtensionMain\"\]\)\])")
OTHER_CODE = (".m", ".mm", ".c", ".cc", ".cpp", ".cxx", ".s", ".S", ".metal")
SQL = re.compile(
    r"\bDELETE\s+FROM\b|\bDROP\s+(TABLE|COLUMN)\b|\b(INSERT\s+OR\s+)?REPLACE\s+INTO\b|"
    r"\bINSERT\s+OR\s+REPLACE\b|\bON\s+DELETE\s+(CASCADE|SET)\b", re.I)


def files(tree, *suffixes):
    for base, dirs, names in os.walk(tree):
        dirs[:] = sorted(d for d in dirs if d not in SKIP)
        for name in sorted(names):
            if name.endswith(suffixes):
                yield os.path.relpath(os.path.join(base, name), tree)


def read(tree, path):
    with open(os.path.join(tree, path), encoding="utf-8") as f:
        return f.read()


def without_comments(text):
    """Swift without what follows `//`, except where that is in a string or an address."""
    lines = []
    for line in text.split("\n"):
        for start in re.finditer("//", line):
            before, after = line[:start.start()], line[start.end():]
            # With half a quotation on either side it may be inside of a string, and then nothing is cut.
            if not before.endswith(":") and before.count('"') % 2 == 0 and after.count('"') % 2 == 0 \
                    and "\\(" not in before:
                line = before
                break
        lines.append(line)
    return "\n".join(lines)


def check(tree, policy):
    found = []
    meta = subprocess.run(["cargo", "metadata", "--no-deps", "--offline", "--format-version", "1"],
                          cwd=tree, capture_output=True, text=True)
    if meta.returncode:
        return ["cargo metadata failed: " + meta.stderr.strip()[-300:]]
    crates = policy["crates"]
    for package in json.loads(meta.stdout)["packages"]:
        name = package["name"]
        if name not in crates:
            found.append("%s: crate is not classified in guard/boundaries.json" % name)
            continue
        # Development dependencies are not linked into the product.
        used = {d["name"] for d in package["dependencies"] if d["kind"] != "dev"}
        for extra in sorted(used - set(crates[name]["dependencies"])):
            found.append("%s: dependency not allowed: %s" % (name, extra))
        if crates[name]["kind"] != "test":
            for dep in sorted(d for d in used if crates.get(d, {}).get("kind") == "test"):
                if dep not in crates[name].get("test_links", []):
                    found.append("%s: product crate links test code: %s" % (name, dep))
        root = os.path.relpath(os.path.dirname(package["manifest_path"]), os.path.realpath(tree))
        entry = [t["src_path"] for t in package["targets"] if "lib" in t["kind"]]
        if crates[name]["kind"] == "core":
            text = "".join(open(e, encoding="utf-8").read() for e in entry)
            for needed in ("#![no_std]", "#![forbid(unsafe_code)]"):
                if not re.search("^" + re.escape(needed) + "$", text, re.M):
                    found.append("%s: core crate must declare %s" % (name, needed))
            for path in files(os.path.join(tree, root), ".rs"):
                if re.search(r"extern crate std|\bstd::", read(os.path.join(tree, root), path)):
                    found.append("%s/%s: core crate reaches for std" % (root, path))
    excepted = set(policy["lint_exceptions"])
    for path in files(tree, ".rs"):
        text = read(tree, path)
        code = re.sub(r"//.*", "", text)
        if path not in excepted:
            found += scan(path, code, RUST, "forbidden call")
            found += scan(path, code, RUST_NETWORK, "reaches the network")
            found += [f for f in scan(path, code, RUST_NEW, "makes a file")
                      if re.sub(r"\s", "", f.rsplit(": ", 1)[1]) not in MAKERS.get(path, ())]
            is_test = TESTS.match(path) or not path.startswith("crates/") or crates.get(path.split("/")[1], {}).get("kind") == "test"
            if not is_test:
                found += [f for f in scan(path, code, RUST_READ, "opens a file to read it")
                          if re.sub(r"\s", "", f.rsplit(": ", 1)[1]) not in OPENERS.get(path, ())]
            # The lints that forbid a call are part of clippy's groups `style` and `all`.
            if re.search(r"(allow|expect)\s*\([^)]*(disallowed_(methods|types)|clippy\s*::\s*(all|style)|\bwarnings)\b", code):
                found.append(path + ": opts out of the preservation lints")
        found += scan(path, code, SQL, "destructive SQL")
    exporter = os.path.join(tree, EXPORTER)
    if os.path.exists(exporter) and hashlib.sha256(read(tree, EXPORTER).encode()).hexdigest() != policy["exporter"]:
        found.append(EXPORTER + ": makes files and is not the file that was checked")
    for reader in (READER, FOLDER):
        if os.path.exists(os.path.join(tree, reader)) \
                and hashlib.sha256(read(tree, reader).encode()).hexdigest() != policy["readers"].get(reader):
            found.append(reader + ": opens photos and is not the file that was checked")
    for path in files(tree, ".sql"):
        found += scan(path, re.sub(r"--.*", "", read(tree, path)), SQL, "destructive SQL")
    for path in files(tree, ".swift"):
        if "/Generated/" not in path:
            code = without_comments(read(tree, path))
            if path == PICKER:
                for word in PICKS:
                    code = code.replace(word, "")
                if re.search(r"bookmarkData\((?!options: \[\.withSecurityScope, \.securityScopeAllowOnlyReadAccess\]\))", code):
                    found.append(path + ": remembers a folder for more than reading")
            else:
                found += scan(path, code, HANDED, "takes a folder from somewhere else")
            if path not in LINKED:
                found += scan(path, code, LINK, "talks to another program")
            found += [f for f in scan(path, code, SWIFT, "forbidden call") if not (path == FINDING and f.rsplit(": ", 1)[1] in FINDS)]
            found += [f for f in scan(path, code, SWIFT_NEW, "makes a file") if not f.endswith(": " + SWIFT_MAKERS.get(path, "-"))
                      and not (path == SAVING and f.rsplit(": ", 1)[1] in SAVES) and not (path == FINDING and f.rsplit(": ", 1)[1] in FINDS)]
            if path not in STARTERS:
                found += scan(path, code, STARTS, "starts a program")
            if path in SEALED:
                if hashlib.sha256(read(tree, path).encode()).hexdigest() != policy["online"].get(path):
                    found.append(path + ": goes online and is not the file that was checked")
            else:
                found += scan(path, code, NETWORK, "reaches the network")
                found += [f for f in scan(path, code, READ, "reads from an address")
                          if not f.endswith(tuple(": " + name for name in READERS.get(path, ("-",))))]
            if path in CLOSED and hashlib.sha256(read(tree, path).encode()).hexdigest() != policy["closed"].get(path):
                found.append(path + ": uses what no other file may and is not the file that was checked")
            for name in IMPORT.findall(code):
                if name not in policy["imports"] and name not in SPECIAL.get(path, ()):
                    found.append("%s: import not allowed: %s" % (path, name))
            if os.path.basename(path).startswith("Package"):
                found += scan(path, code, PACKAGE, "brings in other code")
    for base, dirs, names in os.walk(tree):
        dirs[:] = sorted(d for d in dirs if d not in (".git", ".build") and os.path.join(base, d) != os.path.join(tree, "target"))
        for name in sorted(names):
            if name.endswith(".swift"):
                path = os.path.relpath(os.path.join(base, name), tree)
                text = read(tree, path)
                found += scan(path, text, CLOUD, "names a model on Apple's servers")
                # Another file there could give `open` or `lstat` a meaning of its own, and this program may write. This looks
                # into every folder, because whoever builds the program does.
                for alone, part in ((SAVING, "the part that saves"), (FINDING, "the part that looks for faces")):
                    if path.startswith(os.path.dirname(alone) + "/") and path != alone:
                        found.append(path + ": is a second file in " + part)
                found += scan(path, text, MODELS, "loads or fetches a model")
                found += ["%s: import not allowed: %s" % (path, word) for word, home in NAMED.items() if word in text and path != home]
    for name in sorted(os.listdir(os.path.join(tree, BUNDLE))) if os.path.isdir(os.path.join(tree, BUNDLE)) else ():
        if not name.endswith((".entitlements", ".plist")):
            continue
        with open(os.path.join(tree, BUNDLE, name), "rb") as f:
            said = plistlib.load(f)
        if name.endswith(".plist"):
            found += ["%s%s: says more than it may: %s" % (BUNDLE, name, key) for key in sorted(set(said) - SAYS)]
        elif said != {right: True for right in RIGHTS.get(name, ())}:
            found.append(BUNDLE + name + ": has not the rights that were agreed on")
    if os.path.exists(os.path.join(tree, PARTS)) and hashlib.sha256(read(tree, PARTS).encode()).hexdigest() != policy["parts"]:
        found.append(PARTS + ": says what each program is built from and is not the file that was checked")
    page = {"apps/" + path for path in files(os.path.join(tree, "apps"), *PAGE_PARTS)}
    for path in sorted(page | set(policy["page"])):
        if path not in page:
            found.append(path + ": a part of the page with the map is missing")
        elif hashlib.sha256(read(tree, path).encode()).hexdigest() != policy["page"].get(path):
            found.append(path + ": is part of a page and is not the file that was checked")
    for path in files(os.path.join(tree, "apps"), *OTHER_CODE):
        found.append("apps/%s: only Swift is looked at here" % path)
    lints = read(tree, "clippy.toml")
    for name in policy["required_lints"]:
        if not re.search(r'^\s*\{ path = "%s",' % re.escape(name), lints, re.M):
            found.append("clippy.toml: no longer disallows " + name)
    return found


def scan(path, text, pattern, what):
    return ["%s:%d: %s: %s" % (path, text.count("\n", 0, m.start()) + 1, what, m.group(0).strip())
            for m in pattern.finditer(text)]


def edit(path, change):
    def apply(tree):
        full = os.path.join(tree, path)
        before = read(tree, path) if os.path.exists(full) else ""
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as f:
            f.write(change(before))
        if change(before) == before:
            raise SystemExit("FAIL: mutation had no effect: " + path)
    return apply


DOMAIN = "crates/folium-domain/"
MUTATIONS = [
    ("domain gains a storage dependency", "dependency not allowed: rusqlite",
     edit(DOMAIN + "Cargo.toml", lambda s: s.replace("[dependencies]", "[dependencies]\nrusqlite = \"*\""))),
    ("domain drops no_std", "must declare #![no_std]",
     edit(DOMAIN + "src/lib.rs", lambda s: s.replace("#![no_std]\n", ""))),
    ("domain links std", "reaches for std",
     edit(DOMAIN + "src/lib.rs", lambda s: s + "\nextern crate std;\n")),
    ("a crate deletes a file", "forbidden call: remove_file",
     edit("crates/folium-testkit/src/lib.rs", lambda s: s + "\nfn x() { let _ = std::fs::remove_file(\"a\"); }\n")),
    ("a crate opts out of the lints", "opts out",
     edit("crates/folium-testkit/src/lib.rs", lambda s: "#![allow(clippy::disallowed_methods)]\n" + s)),
    ("an unclassified crate appears", "not classified",
     edit("crates/extra/Cargo.toml", lambda _: "[package]\nname='extra'\nversion='0.0.0'\n[lib]\npath='l.rs'\n")),
    ("a migration drops history", "destructive SQL: DELETE FROM",
     edit("crates/folium-testkit/src/m.sql", lambda _: "DELETE FROM copies;\n")),
    ("the app deletes a file", "forbidden call: removeItem",
     edit("apps/macos/X.swift", lambda _: "try FileManager.default.removeItem(at: u)\n")),
    ("the app changes a file by its path", "forbidden call: forUpdatingAtPath",
     edit("apps/macos/X.swift", lambda _: "let h = FileHandle(forUpdatingAtPath: path)\n")),
    ("the app changes who may read a file", "forbidden call: setAttributes",
     edit("apps/macos/X.swift", lambda _: "try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)\n")),
    ("the app renames in the system's way", "forbidden call: renamex_np",
     edit("apps/macos/X.swift", lambda _: "renamex_np(a, b, 4)\n")),
    ("the app starts a program", "starts a program: Process",
     edit("apps/macos/X.swift", lambda _: "let process = Process()\n")),
    ("the app starts a program in other words", "starts a program: Process",
     edit("apps/macos/X.swift", lambda _: "let process: Process = .init()\n")),
    ("the app has the shell start one", "starts a program: system(",
     edit("apps/macos/X.swift", lambda _: "system(\"ls\")\n")),
    ("the app goes online", "reaches the network: URLSession",
     edit("apps/macos/X.swift", lambda _: "let (d, _) = try await URLSession.shared.data(from: u)\n")),
    ("the app goes online behind an address", "reaches the network: URLSession",
     edit("apps/macos/X.swift", lambda _: "let a = \"x://y\"; URLSession.shared.dataTask(with: a)\n")),
    ("the app goes online behind a string", "reaches the network: URLSession",
     edit("apps/macos/X.swift", lambda _: "let a = f(\"\\(g(\"a\"))//b\"); URLSession.shared.dataTask(with: a)\n")),
    ("the app reads an address as a file", "reaches the network: URL(",
     edit("apps/macos/X.swift", lambda _: "let d = try Data(contentsOf: URL(string: s)!)\n")),
    ("the app makes an address in other words", "reaches the network: .init(string:",
     edit("apps/macos/X.swift", lambda _: "let u: URL? = .init(string: s)\n")),
    ("the app shows a page", "import not allowed: WebKit",
     edit("apps/macos/X.swift", lambda _: "@preconcurrency import WebKit\n")),
    ("the app shows Apple's map", "import not allowed: MapKit",
     edit("apps/macos/X.swift", lambda _: "import struct MapKit.Map\n")),
    ("the app opens a socket", "reaches the network: socket(",
     edit("apps/macos/X.swift", lambda _: "let s = socket(AF_INET, SOCK_STREAM, 0)\n")),
    ("the one file online asks somebody else", "not the file that was checked",
     edit(ONLINE, lambda s: s.replace("api.maptiler.com", "api.example.com"))),
    ("the one file online follows an answer", "not the file that was checked",
     edit(ONLINE, lambda s: s.replace("completionHandler(nil)", "completionHandler(request)"))),
    ("albums go to somebody else", "not the file that was checked",
     edit(SITE, lambda s: s.replace("folium.munkyc.dev", "folium.example.com"))),
    ("what sends albums follows an answer", "not the file that was checked",
     edit(SITE, lambda s: s.replace("completionHandler(nil)", "completionHandler(request)"))),
    ("something new can be sent to the site", "not the file that was checked",
     edit(SAYINGS, lambda s: s.replace("    case look\n", "    case look\n    case original(Data)\n", 1))),
    ("another file of the app saves", "makes a file: NSSavePanel",
     edit("apps/macos/X.swift", lambda _: "let panel = NSSavePanel()\n")),
    ("another file beside the one that saves makes a file", "makes a file: O_CREAT",
     edit("apps/macos/Sources/FoliumSave/X.swift", lambda _: "let new = open(path, O_CREAT, 0o644)\n")),
    ("the part that saves gets a second file", "is a second file in the part that saves",
     edit("apps/macos/Sources/FoliumSave/X.swift", lambda _: "func lstat(_ path: String) -> Int32 { -1 }\n")),
    ("the part that saves gets a second file in a folder", "is a second file in the part that saves",
     edit("apps/macos/Sources/FoliumSave/Generated/X.swift", lambda _: "func lstat(_ path: String) -> Int32 { -1 }\n")),
    ("the part that looks for faces gets a second file", "is a second file in the part that looks for faces",
     edit("apps/macos/Sources/FoliumFaces/Generated/X.swift", lambda _: "func unlink(_ path: String) -> Int32 { -1 }\n")),
    ("the part that looks for faces takes another file away", "uses what no other file may and is not the file that was checked",
     edit("apps/macos/Sources/FoliumFaces/main.swift", lambda s: s.replace("unlink(Self.file.path)", "unlink(name)"))),
    ("the part that looks for faces empties a library", "forbidden call: deleteAllAssets",
     edit("apps/macos/Sources/FoliumFaces/main.swift", lambda s: s + "\n// analyzer.deleteAllAssets()\nlet x = { a.deleteAllAssets() }\n")),
    ("another file looks for faces", "import not allowed: MediaIntelligence",
     edit("apps/macos/Sources/FoliumKit/X.swift", lambda _: "import struct MediaIntelligence.FaceGroupAnalyzer\n")),
    ("the file that saves opens an old one", "not the file that was checked",
     edit(SAVING, lambda s: s.replace("O_WRONLY | O_CREAT | O_EXCL", "O_WRONLY | O_CREAT"))),
    ("the file that saves opens one for both", "makes a file: O_RDWR",
     edit(SAVING, lambda s: s.replace("O_WRONLY | O_CREAT | O_EXCL", "O_RDWR"))),
    ("the file that saves removes one", "forbidden call: unlink",
     edit(SAVING, lambda s: s.replace("defer { close(back) }", "defer { close(back); unlink(file) }"))),
    ("the file that saves lets macOS ask whether to replace", "not the file that was checked",
     edit(SAVING, lambda s: s.replace("        panel.delegate = self\n", ""))),
    ("the part that saves goes online", "has not the rights that were agreed on",
     edit(BUNDLE + "Save.entitlements", lambda s: s.replace("<dict>", "<dict><key>com.apple.security.network.client</key><true/>"))),
    ("Folium itself may write where somebody picks", "has not the rights that were agreed on",
     edit(BUNDLE + "Folium.entitlements", lambda s: s.replace("user-selected.read-only", "user-selected.read-write"))),
    ("another file asks the model of macOS", "import not allowed: FoundationModels",
     edit("apps/macos/X.swift", lambda _: "import FoundationModels\n")),
    ("the file with the model asks something else", "uses what no other file may and is not the file that was checked",
     edit(SUGGESTING, lambda s: s.replace("Give keywords for this photo.", "Who is in this photo?"))),
    ("the file with the model asks Apple's servers", "names a model on Apple's servers: PrivateCloudComputeLanguageModel",
     edit(SUGGESTING, lambda s: s.replace("LanguageModelSession(", "LanguageModelSession(model: PrivateCloudComputeLanguageModel(), "))),
    ("another file names the model on Apple's servers", "names a model on Apple's servers: PrivateCloudComputeLanguageModel",
     edit("apps/macos/X.swift", lambda _: "let m = /* // */ PrivateCloudComputeLanguageModel()\n")),
    ("a file in a skipped folder names the model on Apple's servers", "names a model on Apple's servers: PrivateCloudComputeLanguageModel",
     edit("apps/macos/Sources/FoliumApp/design/X.swift", lambda _: "let m = PrivateCloudComputeLanguageModel()\n")),
    ("another file hides that it asks the model of macOS", "import not allowed: FoundationModels",
     edit("apps/macos/Sources/FoliumApp/Generated/X.swift", lambda _: "import /* x */ `FoundationModels`\n")),
    ("the file with the model goes online", "reaches the network: URLSession",
     edit(SUGGESTING, lambda s: s + "\nlet s = URLSession.shared\n")),
    ("the file with the model makes a file", "makes a file: fopen",
     edit(SUGGESTING, lambda s: s + "\nlet f = fopen(path, \"w\")\n")),
    ("another file asks for word meanings", "import not allowed: NaturalLanguage",
     edit("apps/macos/X.swift", lambda _: "import NaturalLanguage\n")),
    ("the file with the word meanings does more", MEANINGS + ": uses what no other file may and is not the file that was checked",
     edit(MEANINGS, lambda s: s.replace("for: .english", "for: .german"))),
    ("the file with the word meanings writes its list", MEANINGS + ": uses what no other file may and is not the file that was checked",
     edit(MEANINGS, lambda s: s + "\nlet w: () = try NLEmbedding.write([:], language: .english, revision: 1, to: place)\n")),
    ("the file with the word meanings opens another list", "reads from an address: NLEmbedding(contentsOf:",
     edit(MEANINGS, lambda s: s + "\nlet l = try NLEmbedding(contentsOf: place)\n")),
] + [
    ("the file with the word meanings names " + name, "loads or fetches a model: " + name,
     edit(MEANINGS, lambda s, name=name: s + "\nlet m = %s.self\n" % name))
    for name in ("NLContextualEmbedding", "NLModel", "NLGazetteer", "NLTagger", "requestAssets")
] + [
    ("another file fetches a model", "loads or fetches a model: requestAssets",
     edit("apps/macos/Sources/FoliumApp/Generated/X.swift", lambda _: "m.requestAssets { _, _ in }\n")),
    ("another file talks to the hardware", "import not allowed: IOKit",
     edit("apps/macos/X.swift", lambda _: "import IOKit.ps\n")),
    ("the file that asks for the plug does more", PLUG + ": uses what no other file may and is not the file that was checked",
     edit(PLUG, lambda s: s + "\nlet port = IOServiceGetMatchingService(kIOMainPortDefault, nil)\n")),
    ("the installed app asks for Apple's servers", "has not the rights that were agreed on",
     edit(BUNDLE + "Folium.entitlements", lambda s: s.replace("<dict>", "<dict><key>com.apple.developer.private-cloud-compute</key><true/>"))),
    ("another file makes keys", "import not allowed: CryptoKit",
     edit("apps/macos/X.swift", lambda _: "import CryptoKit\n")),
    ("the test that stands in goes online", "not the file that was checked",
     edit(ONLINE_TEST, lambda s: s.replace("wasRedirectedTo", "didLoad"))),
    ("the app reads from an address it was given", "reads from an address: NSImage(contentsOf:",
     edit("apps/macos/X.swift", lambda _: "let i = NSImage(contentsOf: style.sprite)\n")),
    ("the app reads a page with pictures", "reads from an address: documentType",
     edit("apps/macos/X.swift", lambda _: "let a = try NSAttributedString(data: d, options: [.documentType: t])\n")),
    ("the app plays from an address", "reads from an address: AVPlayer",
     edit("apps/macos/X.swift", lambda _: "let p = AVPlayer(url: page)\n")),
    ("the player gets an address", "reads from an address: AVPlayer(url:",
     edit("apps/macos/Sources/FoliumApp/Playing.swift", lambda s: s.replace("AVPlayer()", "AVPlayer(url: page)"))),
    ("the player gets an address in another way", "reads from an address: AVPlayerItem(url:",
     edit("apps/macos/Sources/FoliumApp/Playing.swift", lambda s: s.replace("AVPlayerItem(asset: asset)", "AVPlayerItem(url: page)"))),
    ("the player gets a list", "reads from an address: AVPlayerLooper",
     edit("apps/macos/Sources/FoliumApp/Playing.swift", lambda s: s + "\nlet l = AVPlayerLooper(player: p)\n")),
    ("the app keeps something in iCloud", "reaches the network: NSUbiquitousKeyValueStore",
     edit("apps/macos/X.swift", lambda _: "NSUbiquitousKeyValueStore.default.set(1, forKey: k)\n")),
    ("the app brings in a package", "brings in other code: .package(",
     edit("apps/macos/Package.swift", lambda s: s + '\npackage.dependencies = [.package(path: "x")]\n')),
    ("the app has code in C", "only Swift is looked at here",
     edit("apps/macos/Sources/x/x.c", lambda _: "int x;\n")),
    ("a crate goes online", "reaches the network: std::net",
     edit("crates/folium-testkit/src/lib.rs", lambda s: s + "\nfn x() { let _ = std::net::TcpStream::connect(\"a\"); }\n")),
    ("a crate renames in the system's way", "forbidden call: renamex_np",
     edit("crates/folium-testkit/src/lib.rs", lambda s: s + "\nfn x() { sys::renamex_np(); }\n")),
    ("another crate makes a file", "makes a file: File::create_new",
     edit("crates/folium-catalog/src/edits.rs", lambda s: s + "\nfn x() { let _ = std::fs::File::create_new(\"a\"); }\n")),
    ("another crate makes a folder", "makes a file: create_dir_all",
     edit("crates/folium-ffi/src/edits.rs", lambda s: s + "\nfn x() { let _ = std::fs::create_dir_all(\"a\"); }\n")),
    ("another crate gives a file another name", "makes a file: File as",
     edit("crates/folium-catalog/src/edits.rs", lambda s: s + "\nuse std::fs::File as F; fn x() { let _ = F::create_new(\"a\"); }\n")),
    ("the exporter makes folders", "makes a file: create_dir",
     edit(EXPORTER, lambda s: s + "\nfn x() { let _ = std::fs::create_dir(\"a\"); }\n")),
    ("the exporter accepts every disk", "makes files and is not the file that was checked",
     edit(EXPORTER, lambda s: s.replace("return Err(Refusal::OtherDisk);", ""))),
    ("the exporter gets a crate that can do more", "dependency not allowed: rusqlite",
     edit("crates/folium-export/Cargo.toml", lambda s: s.replace("[dependencies]", "[dependencies]\nrusqlite = \"*\""))),
    ("another crate opens a file", "opens a file to read it: File::open",
     edit("crates/folium-ffi/src/library.rs", lambda s: s + "\nfn x() { let _ = std::fs::File::open(\"a\"); }\n")),
    ("another crate reads a file", "opens a file to read it: fs::read",
     edit("crates/folium-catalog/src/edits.rs", lambda s: s + "\nfn x() { let _ = std::fs::read(\"a\"); }\n")),
    ("another crate opens a file in other words", "opens a file to read it: File>::open",
     edit("crates/folium-catalog/src/edits.rs", lambda s: s + "\nfn x() { let _ = <std::fs::File>::open(\"a\"); }\n")),
    ("another crate lists a folder", "opens a file to read it: .read_dir",
     edit("crates/folium-ffi/src/library.rs", lambda s: s + "\nfn x() { let _ = Path::new(\"a\").read_dir(); }\n")),
    ("another crate lists a folder in other words", "opens a file to read it: Path::read_dir",
     edit("crates/folium-ffi/src/library.rs", lambda s: s + "\nfn x() { let _ = Path::read_dir(Path::new(\"a\")); }\n")),
    ("another crate takes all calls for files", "opens a file to read it: fs::*",
     edit("crates/folium-ffi/src/library.rs", lambda s: s + "\nuse std::fs::*; fn x() { let _ = read(\"a\"); }\n")),
    ("another crate opens a file to write", "opens a file to read it: OpenOptions",
     edit("crates/folium-ffi/src/library.rs", lambda s: s + "\nfn x() { let _ = std::fs::OpenOptions::new().write(true).open(\"a\"); }\n")),
    ("a file with a name like a test opens a file", "opens a file to read it: File::open",
     edit("crates/folium-ffi/src/contests.rs", lambda _: "fn x() { let _ = std::fs::File::open(\"a\"); }\n")),
    ("a crate opts out of all lints", "opts out",
     edit("crates/folium-ffi/src/library.rs", lambda s: "#![allow(clippy::all)]\n" + s)),
    ("the reader makes a file", "makes a file: OFlags::CREATE",
     edit(READER, lambda s: s.replace("OFlags::RDONLY", "OFlags::CREATE"))),
    ("the reader makes a folder", "makes a file: mkdirat",
     edit(READER, lambda s: s + "\nfn x(t: &OwnedFd) { let _ = rustix::fs::mkdirat(t, \"a\", Mode::RWXU); }\n")),
    ("the reader removes a file", "forbidden call: unlinkat",
     edit(READER, lambda s: s + "\nfn x(t: &OwnedFd) { let _ = rustix::fs::unlinkat(t, \"a\", rustix::fs::AtFlags::empty()); }\n")),
    ("the reader changes a date", "forbidden call: utimensat",
     edit(READER, lambda s: s + "\nfn x() { rustix::fs::utimensat(); }\n")),
    ("the reader takes a disk that can be written to", "opens photos and is not the file that was checked",
     edit(READER, lambda s: s.replace("return Err(Refusal::Writable);", ""))),
    ("the reader follows links", "opens photos and is not the file that was checked",
     edit(READER, lambda s: s.replace(" | OFlags::NOFOLLOW", ""))),
    ("the reader makes a file in the folder", "makes a file: OFlags::CREATE",
     edit(FOLDER, lambda s: s.replace("OFlags::RDONLY", "OFlags::CREATE"))),
    ("the reader takes a folder that can be written to", FOLDER + ": opens photos and is not the file that was checked",
     edit(FOLDER, lambda s: s.replace("Err(Refusal::Writable)", "Ok(folder)"))),
    ("the reader follows links in the folder", FOLDER + ": opens photos and is not the file that was checked",
     edit(FOLDER, lambda s: s.replace(" | OFlags::NOFOLLOW", ""))),
    ("the reader gets a crate that can do more", "dependency not allowed: rusqlite",
     edit("crates/folium-reader/Cargo.toml", lambda s: s.replace("[dependencies]", "[dependencies]\nrusqlite = \"*\""))),
    ("the app opens a file to write", "makes a file: fopen",
     edit("apps/macos/X.swift", lambda _: "let f = fopen(path, \"w\")\n")),
    ("the app opens one in the system's way", "makes a file: O_CREAT",
     edit("apps/macos/X.swift", lambda _: "let f = open(path, O_CREAT | O_TRUNC, 0o644)\n")),
    ("the app writes a stream", "makes a file: OutputStream",
     edit("apps/macos/X.swift", lambda _: "let s = OutputStream(toFileAtPath: p, append: false)\n")),
    ("the app offers to replace a file", "makes a file: NSSavePanel",
     edit("apps/macos/X.swift", lambda _: "let p = NSSavePanel()\n")),
    ("the app writes a picture", "makes a file: CGImageDestinationCreateWithURL",
     edit("apps/macos/X.swift", lambda _: "let d = CGImageDestinationCreateWithURL(u as CFTypeRef as! CFURL, t, 1, nil)\n")),
    ("the app has SwiftUI write", "makes a file: fileExporter",
     edit("apps/macos/X.swift", lambda _: "view.fileExporter(isPresented: $a, item: i) { _ in }\n")),
    ("the installed app may write in the picked folder", "has not the rights that were agreed on",
     edit(BUNDLE + "Folium.entitlements", lambda s: s.replace("selected.read-only", "selected.read-write"))),
    ("the installed app goes online", "has not the rights that were agreed on",
     edit(BUNDLE + "Folium.entitlements", lambda s: s.replace("<dict>", "<dict><key>com.apple.security.network.client</key><true/>"))),
    ("the service may read files", "has not the rights that were agreed on",
     edit(BUNDLE + "Service.entitlements", lambda s: s.replace("<dict>", "<dict><key>com.apple.security.files.user-selected.read-only</key><true/>"))),
    ("the map may read files", "has not the rights that were agreed on",
     edit(BUNDLE + "Map.entitlements", lambda s: s.replace("<dict>", "<dict><key>com.apple.security.files.user-selected.read-only</key><true/>"))),
    ("the map is built with what reads photos", "is not the file that was checked",
     edit(PARTS, lambda s: s + '\ntargets.last!.dependencies.append("FoliumKit")\n')),
    ("what sends albums may read files", "has not the rights that were agreed on",
     edit(BUNDLE + "Send.entitlements", lambda s: s.replace("<dict>", "<dict><key>com.apple.security.files.user-selected.read-only</key><true/>"))),
    ("the map's page may read files", "has not the rights that were agreed on",
     edit(BUNDLE + "Relief.entitlements", lambda s: s.replace("<dict>", "<dict><key>com.apple.security.files.user-selected.read-only</key><true/>"))),
    ("the map can ask for what is near a place", "goes online and is not the file that was checked",
     edit(PIECE, lambda s: s.replace("    case style\n", "    case style\n    case near(String)\n", 1))),
    ("the key goes to the map's page", "goes online and is not the file that was checked",
     edit(STYLE, lambda s: s.replace("has(key, in: entry) ? nil : ", ""))),
    ("the map's page may ask somebody else", "goes online and is not the file that was checked",
     edit(PAGE, lambda s: s.replace("default-src 'none'", "default-src *"))),
    ("the map's page changes", "is part of a page and is not the file that was checked",
     edit(BUNDLE + "Relief/page.mjs", lambda s: s + "\nfetch('data/style');\n")),
    ("another engine draws the map", "is part of a page and is not the file that was checked",
     edit(BUNDLE + "Relief/maplibre-gl.mjs", lambda s: s + "\n")),
    ("another page comes with the app", "is part of a page and is not the file that was checked",
     edit("apps/macos/Sources/FoliumApp/help.html", lambda _: "<p>\n")),
    ("what shows the map shows a page itself", "import not allowed: WebKit",
     edit("apps/macos/Sources/FoliumApp/ReliefHost.swift", lambda s: "import WebKit\n" + s)),
    ("another part runs in a program of its own", "import not allowed: ExtensionKit",
     edit("apps/macos/X.swift", lambda _: "import ExtensionKit\n")),
    ("a program is linked in another way", "brings in other code: unsafeFlags",
     edit("apps/macos/Package.swift", lambda s: s.replace('"_NSExtensionMain"', '"_NSExtensionMain", "-lcurl"'))),
    ("the installed app leaves its sandbox", "has not the rights that were agreed on",
     edit(BUNDLE + "Folium.entitlements", lambda s: s.replace("<true/>", "<false/>", 1))),
    ("the installed app takes documents", "says more than it may: CFBundleDocumentTypes",
     edit(BUNDLE + "Info.plist", lambda s: s.replace("<dict>", "<dict><key>CFBundleDocumentTypes</key><array/>", 1))),
    ("a folder is remembered for writing", "remembers a folder for more than reading",
     edit(PICKER, lambda s: s.replace(", .securityScopeAllowOnlyReadAccess", ""))),
    ("the folder dialog's file starts a program", "starts a program: NSWorkspace",
     edit(PICKER, lambda s: s + "\nfunc go(_ u: URL) { NSWorkspace.shared.open(u) }\n")),
    ("another file opens a remembered folder", "takes a folder from somewhere else",
     edit("apps/macos/X.swift", lambda _: "let is = url.startAccessingSecurityScopedResource()\n")),
    ("another file talks to a service", "talks to another program: NSXPCConnection",
     edit("apps/macos/X.swift", lambda _: "let c = NSXPCConnection(machServiceName: n)\n")),
    ("clippy stops banning rename", "no longer disallows std::fs::rename",
     edit("clippy.toml", lambda s: s.replace("fs::rename", "fs::exists"))),
]


def rejected(number, tree, policy):
    """What is found in a copy of the tree that breaks one rule."""
    _, expected, mutate = MUTATIONS[number]
    with tempfile.TemporaryDirectory(prefix="folium-mutant-") as work:
        copy = os.path.join(os.path.realpath(work), "tree")
        shutil.copytree(tree, copy, ignore=shutil.ignore_patterns(*SKIP))
        mutate(copy)
        return [f for f in check(copy, policy) if expected in f]


def self_test(tree, policy):
    failed = False
    with concurrent.futures.ProcessPoolExecutor() as pool:
        found = list(pool.map(rejected, range(len(MUTATIONS)), itertools.repeat(tree), itertools.repeat(policy)))
    for (label, _, _), hits in zip(MUTATIONS, found):
        failed |= not hits
        print("  %-34s %s" % (label, "rejected: " + hits[0] if hits else "NOT CAUGHT"))
    return not failed


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tree", default=os.path.dirname(HERE))
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    tree = os.path.realpath(args.tree)
    # The policy comes from beside this script, so a trusted copy uses its own.
    with open(os.path.join(HERE, "boundaries.json")) as f:
        policy = json.load(f)
    found = check(tree, policy)
    for line in found:
        print("  " + line)
    ok = not found
    print("Boundaries: " + ("clean" if ok else "%d finding(s)" % len(found)))
    if args.self_test:
        ok = self_test(tree, policy) and ok
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
