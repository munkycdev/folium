"""Puts real photos into the windows of Folium that folium.munkyc.dev shows.

  python3 -B web/art/windows.py --swap       in a checkout that is thrown away afterwards: the made-up library gets these photos
  python3 -B web/art/windows.py --shoot D    on a Mac, after that: the app draws its four windows into the new folder D
  python3 -B web/art/windows.py --keep D     turns them into the pictures of the site, with that of the album (needs Pillow)

The photos are from the National Park Service, which marks each of them as public domain. They are fetched
when they are needed, and none is kept in this repository. Folium's library is set in the same park, so they
are where the map says. The dates and cameras are made up. The job `windows` of web.yml does the first two.
"""
from __future__ import annotations

import concurrent.futures
import io
import os
import shutil
import subprocess
import sys
import time
import urllib.request

TREE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LIBRARY = os.path.join(TREE, "crates/folium-testkit/src/library.rs")
PUBLIC = os.path.join(TREE, "web/src/Folium.Web/wwwroot/pictures")
SOURCE = "https://www.nps.gov/npgallery/GetAsset/%s/proxy/hires"

# The number of a photo in Folium's made-up library, and the photo that takes its place.
PHOTOS = {
    6001: "f265a8db-155d-4519-3eda-5dabc5691791",  # Whale Tail
    6002: "4178e2b8-1dd8-b71b-0ba8-020fe4fe2d41",  # Destruction Island
    6003: "422661e5-1dd8-b71b-0be7-0122a4c8cff2",  # Lake Ozette
    6004: "f25d159b-155d-4519-3e83-b5f99172fd66",  # Coastal sunrise
    6005: "f08ccf70-155d-4519-3ed9-8dc514b15764",  # Driftwood on Kalaloch Beach
    6007: "f24dadd1-155d-4519-3e10-ced6d4a53d50",  # Sunset at Kalaloch
    6008: "f24e5008-155d-4519-3eda-045ff1854699",  # Autumn Elk in the Hoh
    6009: "efcc2831-155d-4519-3e80-d86c5b805fc2",  # Clouds Reflect on Lake Crescent
    6010: "41aee5ae-1dd8-b71b-0bb6-4689b63d9f41",  # Lake Crescent sunrise
    6011: "f2543a6a-155d-4519-3ef2-bc8bdd8715d2",  # Lake Crescent sunset
    6012: "f242f6cc-155d-4519-3e19-4a5a39c58f0f",  # Lake Crescent at Sunset
    6013: "eb9c8714-0a0b-c86f-2203-5634cea60005",  # Reflection on High Mountain Lake
    6014: "41238504-1dd8-b71b-0b2e-0250be0ecdac",  # Mountain Reflection - LaCrosse Basin
    6015: "f25a22eb-155d-4519-3ef2-5d3c75c57bce",  # Forest and Fog
    6016: "f252477a-155d-4519-3efc-ee5a72cf8df8",  # Deer in the Forest, Sol Duc Valley
    6017: "f2599be0-155d-4519-3e5f-344ffd7c58db",  # Hiking in the Sol Duc
    6018: "f2509f09-155d-4519-3e40-4b36b7e83143",  # Autumn leaves
    6020: "f2635eb7-155d-4519-3e05-3178fbac2783",  # Mushroom
    6021: "f25c7f80-155d-4519-3e9e-f13ff255793f",  # Fall foliage
    6022: "4103ffc2-1dd8-b71b-0b60-4a4dd028e7b4",  # Forest Fungus
    6023: "f2494788-155d-4519-3e84-e197f375d490",  # Forest Fungus
    6024: "864455cf-1dd8-b71b-0b01-464158d1ed3e",  # Frosty Leaves
    6025: "3fb44a08-1dd8-b71b-0b01-bc3bffb00b0d",  # Autumn Vine Maple
    6026: "4208b8d1-1dd8-b71b-0b98-799d3c0e2943",  # Coho salmon
    6027: "f2480422-155d-4519-3e69-39db87b07f03",  # Sunrise in the Hoh Rain Forest
    6028: "41fe9988-1dd8-b71b-0b61-cebff53cd04b",  # Bull Elk in the Hoh Rain Forest
    6029: "f24af29f-155d-4519-3ed4-3911bd908a94",  # Bull elk in Hoh Rain Forest
    6030: "f266c62d-155d-4519-3ecb-9a88be18df66",  # Chickadee in the Hoh Rain Forest
    6031: "f2441610-155d-4519-3e99-993f5926c9b9",  # Seastacks and driftwood on Olympic Coast
    6033: "3ffbe9e0-1dd8-b71b-0bdb-e38f81ba494a",  # James Island off the Olympic Coast
    6034: "f248a74f-155d-4519-3e23-a18b6b91424a",  # Ruby Beach tidepool
    6035: "f24b7f59-155d-4519-3eb2-1abb3918c56b",  # Green Anemones in a tidepool
    6036: "ec899c6f-a4f2-6415-9f0c-cd2f905d635f",  # Blood Star
    6037: "f2387395-155d-4519-3eb3-526d3d3078bd",  # Purple crab
    6038: "f265186a-155d-4519-3e30-5393f6dfc919",  # Sand Point trail
    6039: "85f14e2e-1dd8-b71b-0bd5-5bb54446c8df",  # Sunset on the Coast
    6040: "f251a724-155d-4519-3efc-c7cf8b9214ce",  # Sea stacks
    6041: "41b62822-1dd8-b71b-0b70-34bb8b09f417",  # Sunset at Ruby Beach
    6042: "8694e134-1dd8-b71b-0b09-43f2892afa0b",  # Sunset on the Olympic Coast
    6043: "f24a5a69-155d-4519-3e4d-8113c1a7b030",  # Olympic Coast Sea Stacks
    6044: "42499283-1dd8-b71b-0b6e-03c4cbc0e6d8",  # Raindrops on Lupine Leaves
    6046: "404af7d3-1dd8-b71b-0b43-8b97c3593e2c",  # Graves Creek Nature Trail in the Quinault Rain Forest
    6047: "f244c2e3-155d-4519-3e40-78bfa4b38852",  # Madison Falls
    6048: "41bf0829-1dd8-b71b-0b7a-df777cbf78d3",  # Log bridge on Quinault Trail.
    6049: "f249cb8e-155d-4519-3e9c-8e5ade26713f",  # Quinault River near Graves Creek Campground
    6050: "41e9450b-1dd8-b71b-0b41-ae6ab257056e",  # Krause Bottom in the Elwha River
    6051: "857ec8c3-1dd8-b71b-0b95-74c7061346dd",  # Camping along the Elwha River
    6052: "41f17b59-1dd8-b71b-0b42-f928ca0662ac",  # Canoe on Lake Crescent
    6053: "8745e553-1dd8-b71b-0b56-7c955a688c6c",  # Elwha Trail on Hurricane Hill
    6054: "f254d38a-155d-4519-3eb6-7054c374e6cf",  # Olympic Mountains
    6055: "ec5c074b-c838-9936-5c56-a17425416d27",  # Spreading phlox
    6056: "4297cca3-1dd8-b71b-0b97-38a4e45d2aa8",  # Bluebell of Scotland
    6057: "f23d4975-155d-4519-3e8f-147791036f6f",  # Sooty grouse
    6059: "f0a2a981-155d-4519-3e05-a0121df8d6aa",  # Black bear
    6060: "40bb3997-1dd8-b71b-0bb0-91951d27d08b",  # Sooty Grouse on Hurricane Hill
    6061: "f241b0a3-155d-4519-3eaf-f3cce61919e0",  # Valley of Clouds
    6062: "f263ff84-155d-4519-3e8e-5fbe172568ed",  # Summer Wildflowers
    6063: "f0951b77-155d-4519-3e33-f783d776e70b",  # Avalanche lilies
    6064: "f255740c-155d-4519-3e8c-3060e25f8492",  # Wildflowers in the High Country
    6065: "40713730-1dd8-b71b-0b29-58cf59ebba2e",  # Wildflowers along a brook
    6066: "f24ce01e-155d-4519-3e32-326e70f1c078",  # Mountain Wildflowers
    6067: "86c60e61-1dd8-b71b-0b08-579a36ec3374",  # Fresh Snow on Hurricane Ridge
    6068: "864d7517-1dd8-b71b-0b37-1e2bff26dcb5",  # View of the Olympic Mountains
    6069: "4210d4c4-1dd8-b71b-0b71-0bb1bfd99121",  # Snowshoeing on Hurricane Ridge
    6070: "f25becb0-155d-4519-3e83-16f602a37d85",  # Mt. Carrie
    5001: "f2502e9d-155d-4519-3e41-3ed77a4e5e14",  # Ice fall on Blue Glacier
    5002: "41998be1-1dd8-b71b-0b6f-375b092ca0f2",  # Storm King Ranger Station
    5003: "ec3b9dc2-e68d-cc8f-c3c0-b1c1755bb2aa",  # Snowy Subalpine Firs
    5004: "85dcf794-1dd8-b71b-0b43-dadf409278ce",  # Wind-blown mountains
    5011: "42d4a53d-1dd8-b71b-0bf1-e3cff142b69e",  # Autumn on Obstruction Point
    5012: "426e364f-1dd8-b71b-0b07-7c14b96a5813",  # Massif travelers on Mount Olympus
    5013: "f23b93ad-155d-4519-3ee6-278fba6facec",  # Backpacking in the Olympic Mountains
    5021: "87369b54-1dd8-b71b-0b26-0a3e6c5ba687",  # Sea Urchin
    5022: "86167bc5-1dd8-b71b-0b28-875ec91e175e",  # Banana slug
    5023: "4093db6f-1dd8-b71b-0b56-c724980a2661",  # Banana Slug
    5024: "3fd562f4-1dd8-b71b-0b64-743aeb0ede78",  # Chicken of the Woods Polyporus sulphureus
    5025: "41d9ed91-1dd8-b71b-0b15-6cf9ad23d4c5",  # Salamander
    5101: "f26143e9-155d-4519-3e2b-251c4f23c169",  # Mountain view
    5102: "f258f1b7-155d-4519-3e73-54341e60f1c8",  # Sunset at Second Beach
    5103: "f2564c1d-155d-4519-3e89-2d7328bf16ab",  # Sunset at Rialto Beach
    5104: "40d9bfa4-1dd8-b71b-0baa-289a6a1fd308",  # Sunset at Rialto Beach
    5105: "f25128ff-155d-4519-3e82-6c78fb48ade0",  # Sunset in the Mountains
    5106: "f242732a-155d-4519-3e9e-887db5193bf3",  # Griff Creek Trail in the Elwha Valley
    7001: "4024074c-1dd8-b71b-0b27-926f935d587a",  # Kestner Ranch in the Quinault Historic District
    7002: "4142600b-1dd8-b71b-0b41-93585bb7bb70",  # Hall of Mosses
}
VIDEOS = {
    6058: "3f943883-1dd8-b71b-0bdf-2ce391d790e3",  # Olympic Marmot
    6071: "8753c0a6-1dd8-b71b-0b43-504ed80d6cc7",  # Snow on Maple in the Hoh
}

# The window of the archive has a library of its own. Its numbers take photos from above.
AGAIN = {
    8101: 6041, 8102: 6043, 8103: 5102, 8104: 5103, 8105: 6039,
    8210: 6056, 8211: 6053, 8212: 6047, 8213: 6052, 8220: 6046, 8230: 6050, 8231: 6035, 8232: 5022, 8233: 5013,
    8301: 6015, 8302: 6017, 8303: 6048, 8304: 6049, 8305: 6051, 8306: 5023, 8307: 6034, 8308: 6038, 8309: 6054,
    8310: 5101, 8311: 6055,
}

# The part of its window that shows the archive.
ARCHIVE = (270, 80, 1130, 780)

# The album on the page: from left to right, then down.
ALBUM = [
    "41f17b59-1dd8-b71b-0b42-f928ca0662ac",  # Canoe on Lake Crescent
    "f24a5a69-155d-4519-3e4d-8113c1a7b030",  # Olympic Coast Sea Stacks
    "41fe9988-1dd8-b71b-0b61-cebff53cd04b",  # Bull Elk in the Hoh Rain Forest
    "857ec8c3-1dd8-b71b-0b95-74c7061346dd",  # Camping along the Elwha River
]


def fetch(asset):
    for wait in (2, 5, 10, None):
        try:
            with urllib.request.urlopen(SOURCE % asset, timeout=30) as answer:
                return answer.read()
        except OSError:
            if wait is None:
                raise
            time.sleep(wait)


def plain(jpeg):
    """The picture without what its camera wrote, because the library writes its own."""
    out, at = [jpeg[:2]], 2
    while jpeg[at + 1] != 0xDA:
        end = at + 2 + int.from_bytes(jpeg[at + 2:at + 4], "big")
        if not (0xE1 <= jpeg[at + 1] <= 0xED or jpeg[at + 1] == 0xFE):
            out.append(jpeg[at:end])
        at = end
    return b"".join(out + [jpeg[at:]])


def film(still, path):
    """Twelve seconds that come slowly nearer, with the date that the library looks for."""
    if not shutil.which("ffmpeg"):  # A Mac can do without.
        swift = os.path.join(os.path.dirname(os.path.abspath(__file__)), "film.swift")
        subprocess.run(["swift", swift, still, path], check=True)
        return
    subprocess.run(["ffmpeg", "-v", "error", "-loop", "1", "-i", still, "-t", "12", "-r", "15", "-vf",
                    "scale=960:640:force_original_aspect_ratio=increase,crop=960:640,zoompan=z='1+on/1800':d=1:s=960x640:fps=15",
                    "-c:v", "libx264", "-crf", "24", "-pix_fmt", "yuv420p", "-movflags", "use_metadata_tags",
                    "-metadata", "com.apple.quicktime.creationdate=2026-12-20T09:30:00-0800",
                    "-metadata", "com.apple.quicktime.model=iPhone 17 Pro", path], check=True)


def swap():
    folder = os.path.join(os.path.dirname(LIBRARY), "scenes", "site")
    os.makedirs(folder)
    wanted = {**PHOTOS, **VIDEOS}
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for number, jpeg in zip(wanted, pool.map(fetch, wanted.values())):
            with open(os.path.join(folder, "%d.jpg" % number), "wb") as f:
                f.write(plain(jpeg))
    for number in VIDEOS:
        film(os.path.join(folder, "%d.jpg" % number), os.path.join(folder, "%d.mov" % number))
    with open(LIBRARY) as f:
        source = f.read()
    for old, new in (("let scene = SCENES[number as usize % SCENES.len()];", "let scene = site_photo(number);"),
                     ('/IMG_{number}.MOV"), clip(&time)', '/IMG_{number}.MOV"), site_film(number, &time)')):
        if source.count(old) != 1:
            sys.exit("The library has changed: " + old)
        source = source.replace(old, new)
    line = '        %d => include_bytes!("scenes/site/%d.%s"),\n'
    photos = "".join(line % (n, n, "jpg") for n in PHOTOS)
    photos += "".join(line % (n, again, "jpg") for n, again in AGAIN.items())
    films = "".join(line % (n, n, "mov") for n in VIDEOS)
    source += """
fn site_photo(number: u32) -> &'static [u8] {
    match number {
%s        _ => SCENES[number as usize %% SCENES.len()],
    }
}

fn site_film(number: u32, time: &str) -> Vec<u8> {
    let film: &[u8] = match number {
%s        _ => return clip(time),
    };
    let mut bytes = film.to_vec();
    let at = bytes.windows(CLIP_TIME.len()).position(|w| w == CLIP_TIME).expect("its date");
    bytes[at..at + CLIP_TIME.len()].copy_from_slice(time.as_bytes());
    bytes
}
""" % (photos, films)
    with open(LIBRARY, "w") as f:
        f.write(source)


def shoot(folder):
    sys.path.insert(0, os.path.join(TREE, "tools"))
    import app
    app.build(kept_helper=True)
    app.build_window("debug")
    app.SHOTS = ["sources", "places", "edit"]
    app.shoot(folder, "debug")
    # The checks compare colours with the drawn hills, so here only the picture counts.
    checks = os.path.join(folder, "checks")
    subprocess.run([sys.executable, "-B", os.path.join(TREE, "tools/look.py"), "--only", "timeline-hover", "--keep", checks])
    os.rename(os.path.join(checks, "catalog-timeline-hover.png"), os.path.join(folder, "catalog.png"))
    os.rmdir(checks)
    # A Retina screen draws twice the pixels. Those stay in `2x`, and the window gets its size in points.
    os.makedirs(os.path.join(folder, "2x"))
    for name in ("catalog", "places", "edit", "sources"):
        small, large = os.path.join(folder, name + ".png"), os.path.join(folder, "2x", name + ".png")
        os.rename(small, large)
        subprocess.run(["sips", "-z", "860", "1400", large, "--out", small], check=True, stdout=subprocess.DEVNULL)


def keep(folder):
    from PIL import Image, ImageOps
    for name, shot in (("catalog", "catalog"), ("places", "places"), ("edit", "edit"), ("archive", "sources")):
        window = Image.open(os.path.join(folder, shot + ".png")).convert("RGB")
        if name == "archive":
            window = window.crop(ARCHIVE)
        window.save(os.path.join(PUBLIC, "window-%s.webp" % name), quality=84, method=6)
    album = Image.new("RGB", (1200, 900), "#24352D")
    for index, asset in enumerate(ALBUM):
        photo = Image.open(io.BytesIO(fetch(asset))).convert("RGB")
        album.paste(ImageOps.fit(photo, (596, 446), Image.LANCZOS), (index % 2 * 604, index // 2 * 454))
    album.save(os.path.join(PUBLIC, "album.webp"), quality=82, method=6)


if __name__ == "__main__":
    if sys.argv[1:] == ["--swap"]:
        swap()
    elif len(sys.argv) == 3 and sys.argv[1] in ("--shoot", "--keep"):
        {"--shoot": shoot, "--keep": keep}[sys.argv[1]](os.path.abspath(sys.argv[2]))
    else:
        sys.exit(__doc__)
