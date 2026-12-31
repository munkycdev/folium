// Uses the running site in a browser, from the size of a large display to that of a small phone.
//   dotnet publish web/src/Folium.Web -o OUT, and start OUT/Folium.Web.dll in that folder
//   node web/tests/look.mjs [ADDRESS] [FOLDER FOR PICTURES]
// With KEY it also publishes a drawn album there and visits it. KEY is a file of mac.mjs, and the site has to know it:
//   Store__Folder=EMPTY-FOLDER Publisher__Keys__0__Key=$(node web/tests/mac.mjs FILE)
// Needs playwright or playwright-core. CHROME names a browser that is installed already.
import { createRequire } from "node:module";
import { Mac } from "./mac.mjs";
const require = createRequire(import.meta.url);
let playwright;
try { playwright = require("playwright"); } catch { playwright = require("playwright-core"); }

const [address = "http://localhost:5088", folder] = process.argv.slice(2);
const browser = await playwright.chromium.launch(process.env.CHROME ? { channel: process.env.CHROME } : {});
const faults = [];
let done = 0;
const check = (good, says) => { done++; if (!good) faults.push(says); };

// Words lie on a picture, so their contrast is measured on what the browser has drawn, with the words hidden.
async function contrast(page, selector) {
  const words = await page.locator(selector).evaluateAll((all) => all.map((e) => {
    const box = e.getBoundingClientRect();
    return { says: e.textContent.trim().slice(0, 20), size: parseFloat(getComputedStyle(e).fontSize), colour: getComputedStyle(e).color.match(/\d+/g).slice(0, 3).map(Number),
      clip: { x: box.x, y: box.y + scrollY, width: box.width, height: box.height } };
  }));
  await page.evaluate((s) => document.querySelectorAll(s).forEach((e) => { e.style.opacity = 0; }), selector);
  const weak = [];
  for (const word of words) {
    const drawn = (await page.screenshot({ clip: word.clip, fullPage: true })).toString("base64");
    const ratio = await reader.evaluate(async ([data, colour]) => {
      const image = await createImageBitmap(await (await fetch("data:image/png;base64," + data)).blob());
      const canvas = new OffscreenCanvas(image.width, image.height).getContext("2d");
      canvas.drawImage(image, 0, 0);
      const light = (r, g, b) => [r, g, b].map((v) => (v /= 255) <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4)
        .reduce((sum, v, i) => sum + v * [.2126, .7152, .0722][i], 0);
      const pixels = canvas.getImageData(0, 0, image.width, image.height).data, all = [];
      for (let i = 0; i < pixels.length; i += 4) all.push(light(pixels[i], pixels[i + 1], pixels[i + 2]));
      all.sort((a, b) => a - b);
      return (light(...colour) + .05) / (all[Math.floor(all.length * .98)] + .05); // stars may be bright
    }, [drawn, word.colour]);
    if (ratio < (word.size >= 24 ? 3 : 4.5)) weak.push(`${word.says} (${ratio.toFixed(1)})`);
  }
  await page.evaluate((s) => document.querySelectorAll(s).forEach((e) => { e.style.opacity = ""; }), selector);
  return weak;
}
const reader = await browser.newPage();

async function shapes(page, says, title) {
  const odd = await page.locator(".wall li").evaluateAll((all) => all.filter((e) => {
    const picture = e.querySelector("img").getBoundingClientRect(), place = e.getBoundingClientRect();
    return (e.className === "tall" ? picture.height < 1.2 * picture.width : picture.width < 1.3 * picture.height)
      || Math.abs(picture.width - place.width) > 1 || place.right > innerWidth;
  }).length);
  check(!odd, says(`${odd} pictures of ${title} have the wrong shape`));
}

async function visit(name, height, touch, page, says, look, go) {
  // The link of an invitation opens the album, and its code stays in no address.
  await page.goto(`${address}/open#${code}`);
  await page.locator(".wall").waitFor();
  const home = page.url();
  check(home === `${address}/a/${album}`, says("the link of an invitation leads to " + home));
  await look("album");
  const weak = await contrast(page, ".cover h1, .cover p");
  check(!weak.length, says("too little contrast with a white cover: " + weak.join(", ")));
  const title = await page.locator(".cover h1").boundingBox();
  check(title.y >= 0 && title.y + title.height < height, says("the title of the album is not on the first screen"));
  await shapes(page, says, "album");
  const widths = await page.locator(".wall li").evaluateAll((all) => new Set(all.map((e) => Math.round(e.offsetWidth))).size);
  check(widths === 1, says("the pictures of the album have different widths"));

  await go(() => page.locator(".wall a").first().click());
  await look("photo");
  const stage = await page.locator(".stage").boundingBox();
  check(Math.abs(stage.height - height) < 1, says("the picture does not fill the screen"));
  const first = page.url();
  check(await page.locator("#before").count() === 0, says("the first picture has one before it"));
  await go(() => page.keyboard.press("ArrowRight"));
  await look("upright");
  await go(() => page.keyboard.press("ArrowLeft"));
  check(page.url() === first, says("the arrow keys do not lead there and back"));
  if (touch) {
    await go(() => page.evaluate(() => {
      const at = (x) => new Touch({ identifier: 1, target: document.body, clientX: x, clientY: 300 });
      document.body.dispatchEvent(new TouchEvent("touchstart", { bubbles: true, touches: [at(280)], changedTouches: [at(280)] }));
      document.body.dispatchEvent(new TouchEvent("touchend", { bubbles: true, touches: [], changedTouches: [at(80)] }));
    }));
    check((await page.title()).startsWith("2 of 10"), says("a swipe does not lead to the next picture"));
  }
  await page.goto(first);
  await page.locator("#after").focus();
  for (let n = 2; n <= sizes.length; n++) {
    await go(() => page.keyboard.press("Enter"));
    check((await page.title()).startsWith(`${n} of 10`), says(`the title does not say that it is picture ${n}`));
    if (n < sizes.length) check(await page.locator("#after:focus").count() === 1, says("Next loses the focus of the keyboard"));
  }
  check(await page.locator("#after").count() === 0, says("the last picture has one behind it"));
  await go(() => page.keyboard.press("Escape"));
  check(page.url().startsWith(home + "#"), says("Escape does not lead back to the album"));
  await page.goto(home);
  await go(() => page.locator(".wall a").first().click());
  for (let n = 0; n < 3; n++) await go(() => page.locator("#after").click());
  await go(() => page.goBack());
  check(page.url() === home, says("Back goes through every picture instead of to the album"));

  for (const id of Object.keys(others)) {
    await page.goto(`${address}/open#${id}`);
    await page.waitForURL("**/a/" + id);
    await look(id);
    await shapes(page, says, id);
    const weak = await contrast(page, ".cover h1, .cover p");
    check(!weak.length, says(`too little contrast on ${id}: ` + weak.join(", ")));
    const [words, line] = await Promise.all([".cover p", ".introduction"].map((s) => page.locator(s).boundingBox()));
    check(words.y + words.height <= line.y, says("a long title runs into the introduction"));
    await go(() => page.locator(".wall a").first().click());
    const [back, heading] = await Promise.all(["#close", ".stage h1"].map((s) => page.locator(s).boundingBox()));
    check(back.height < 50 && (heading.width < 2 || back.x + back.width <= heading.x), says("a long title leaves no room for the way back"));
    await look(id + "-photo");
  }
}

// Ten drawn photos: lying, upright, square, very wide and very small. The cover is white, the worst case for words on it.
const sizes = [[2048, 1365], [1365, 2048], [2048, 1365], [2048, 640], [2048, 1365], [1536, 2048], [1500, 1500], [2048, 1365], [500, 333], [2048, 1152]];
const album = "drawnhills22", code = "CEDAR-7K2M-Q9X4-HT3B", spare = "CEDAR-1111-2222-3333";
// Albums of other shapes, made of the same photos, with the longest title and an introduction below it.
const others = { talls2222222: [1, 5, 1, 5, 1], single222222: [1], ending222222: [0, 2, 4, 1, 5] };
const longest = "Everything that we saw between the first evening in the hills and the last morning by the sea ".repeat(3).slice(0, 199);
const mac = process.env.KEY ? await Mac.from(process.env.KEY, address) : null;
if (mac) {
  const draw = (n, width, height) => reader.evaluate(async ([n, width, height]) => {
    const canvas = new OffscreenCanvas(width, height), g = canvas.getContext("2d");
    const sky = g.createLinearGradient(0, 0, 0, height);
    sky.addColorStop(0, n ? `hsl(${200 + n * 14} 45% 38%)` : "#FFF");
    sky.addColorStop(1, n ? `hsl(${20 + n * 6} 75% 72%)` : "#FFF");
    g.fillStyle = sky;
    g.fillRect(0, 0, width, height);
    for (let hill = 0; n && hill < 4; hill++) {
      g.fillStyle = `hsl(${150 + n * 8} 24% ${34 - hill * 8}%)`;
      g.beginPath();
      g.moveTo(0, height);
      for (let x = 0; x <= width; x += 8) g.lineTo(x, height * (.52 + hill * .12) + Math.sin(x / width * (5 + hill) + n + hill * 2) * height * .06);
      g.lineTo(width, height);
      g.fill();
    }
    const bytes = new Uint8Array(await (await canvas.convertToBlob({ type: "image/jpeg", quality: .8 })).arrayBuffer());
    return btoa(Array.from(bytes, (b) => String.fromCharCode(b)).join(""));
  }, [n, width, height]).then((data) => {
    // The browser adds a colour profile, which the site refuses. Plain sRGB needs none.
    const file = Buffer.from(data, "base64"), parts = [file.subarray(0, 2)];
    let at = 2;
    for (; file[at + 1] !== 0xDA; at += 2 + file.readUInt16BE(at + 2)) {
      if (file[at + 1] !== 0xE2) parts.push(file.subarray(at, at + 2 + file.readUInt16BE(at + 2)));
    }
    return Buffer.concat([...parts, file.subarray(at)]);
  });
  const pictures = await Promise.all(sizes.map(async ([width, height], n) => {
    const scale = Math.min(1, 1024 / Math.max(width, height));
    return { id: `drawnphoto${n}22`, width, height, small: await mac.picture(await draw(n, Math.round(width * scale), Math.round(height * scale))),
      large: await mac.picture(await draw(n, width, height)) };
  }));
  await mac.enter({ album, kind: "live", edition: { title: "Evenings in the hills", introduction: "A week of long walks.\nThe last evening was the best one.", cover: pictures[0].id, pictures } });
  await mac.invite(album, "drawninvite2", code);
  for (const [id, places] of Object.entries(others)) {
    const chosen = places.map((n, place) => ({ ...pictures[n], id: `${id}${place}` }));
    await mac.enter({ album: id, kind: "live", edition: { title: longest, introduction: "One line below the title.", cover: chosen[0].id, pictures: chosen } });
    await mac.invite(id, "invite" + id, id);
  }
}

for (const [name, width, height] of [["large", 2560, 1300], ["desktop", 1440, 900], ["tablet", 1024, 768], ["pane", 720, 900],
  ["phone", 390, 844], ["sideways", 844, 390], ["small", 320, 640]]) {
  const touch = width < 400;
  const context = await browser.newContext({ viewport: { width, height }, hasTouch: touch, reducedMotion: "reduce" });
  const page = await context.newPage();
  page.setDefaultTimeout(8000);
  const says = (text) => `${name}: ${text}`;
  page.on("console", (m) => { if (m.type() === "error" && !m.text().startsWith("Failed to load resource")) faults.push(says("console: " + m.text())); });
  // A page that is not there answers with an error on purpose. Nothing on a page may.
  page.on("response", (r) => { if (r.status() >= 400 && r.request().resourceType() !== "document") faults.push(says(r.status() + " " + r.url())); });
  page.on("pageerror", (e) => faults.push(says("script: " + e)));

  const look = async (title) => {
    // Pictures further down load as somebody comes near them.
    await page.evaluate(async () => {
      for (const image of document.images) image.loading = "eager";
      await Promise.all([...document.images].map((image) => image.decode().catch(() => {})));
      await document.fonts.ready;
    });
    const seen = await page.evaluate(() => ({
      wide: document.documentElement.scrollWidth - innerWidth,
      missing: [...document.images].filter((i) => !i.naturalWidth).map((i) => i.src),
      small: [...document.querySelectorAll("a, button, input")].filter((e) => !e.closest("p, figcaption"))
        .filter((e) => { const b = e.getBoundingClientRect(); return b.width && b.height < 43.5; }).map((e) => e.outerHTML.slice(0, 80)),
      font: document.fonts.check("20px Newsreader") && [...document.fonts].some((f) => f.status === "loaded"),
    }));
    check(seen.wide <= 0, says(`${title} is ${seen.wide} px too wide`));
    check(!seen.missing.length, says(`${title} misses ${seen.missing}`));
    check(!seen.small.length, says(`${title} has targets that are too small: ${seen.small}`));
    check(seen.font, says(`${title} lacks its typeface`));
    // The bar of munkyc.dev, as Nornis, Bibliotaph and Miseva have it: dark, from edge to edge, the last thing on the page.
    const bar = await page.evaluate(() => {
      const e = document.querySelector(".munkyc-bar");
      if (!e) return "is missing";
      const b = e.getBoundingClientRect(), style = getComputedStyle(e), words = [...e.querySelectorAll("b, span")].map((w) => w.getBoundingClientRect());
      const fonts = [...document.fonts].filter((f) => f.family.includes("Munkyc") && f.status === "loaded").length;
      return [Math.abs(b.bottom + scrollY - document.documentElement.scrollHeight) > 1 && "is not at the end",
        (b.left !== 0 || Math.abs(b.width - innerWidth) > 1) && "does not reach the edges", Math.abs(b.height - 64) > 1 && `is ${b.height} px high`,
        style.backgroundColor !== "rgb(21, 23, 22)" && "has another colour", !style.backgroundImage.includes("contours") && "lacks its lines",
        fonts !== 2 && `has ${fonts} of its 2 fonts`, (words[0].right > words[1].left || words[1].right > b.right - 12) && "is too narrow for its words"].filter(Boolean).join(", ");
    });
    check(!bar, says(`the bar of munkyc.dev on ${title} ${bar}`));
    if (folder) await page.screenshot({ path: `${folder}/${name}-${title}.png`, fullPage: ["first", "album"].includes(title) });
  };
  // Does something that leads to another page, and waits until it is there.
  const go = async (act) => {
    const from = page.url();
    await act();
    await page.waitForURL((url) => url.href !== from);
  };

  await page.goto(address);
  await look("first");
  const weak = await contrast(page, ".dusk h1, .dusk .intro > p, .dusk header a");
  check(!weak.length, says("too little contrast with the picture behind it: " + weak.join(", ")));
  const button = await page.locator(".button").boundingBox();
  check(button.y + button.height < height || height < 400, says("the way to GitHub is below the first screen"));
  const field = await page.getByLabel("Invite code").boundingBox(), open = page.getByRole("button", { name: "Open album" }), key = await open.boundingBox();
  check(field.y < 140 && key.y < 140 && key.x + key.width <= width - 16, says("the field for a code is not at the top"));
  check(field.width > 125 && key.x >= field.x + field.width, says(`the field for a code has only ${field.width} px`));
  check(await page.locator("#code").evaluate((e) => {
    const pen = new OffscreenCanvas(1, 1).getContext("2d"), style = getComputedStyle(e, "::placeholder");
    pen.font = `${style.fontSize} ${style.fontFamily}`;
    const words = pen.measureText(e.placeholder).width;
    pen.font = "16px ui-monospace, Menlo, Consolas, monospace";
    const room = e.clientWidth - parseFloat(getComputedStyle(e).paddingLeft);
    return words <= room && (innerWidth < 360 || pen.measureText("CEDAR-7K2M-Q9X4-HT3B").width <= room);
  }), says("the field for a code cuts off its words or a code"));
  await page.getByRole("link", { name: "Enter your code" }).click();
  await page.waitForFunction(() => document.activeElement.id === "code" && document.activeElement.getBoundingClientRect().top >= 0, null, { timeout: 2000 }).catch(() => faults.push(says("the way to the field does not lead into it")));
  // Not at each size: after ten wrong codes in a minute even a good one has to wait.
  if (name === "desktop" || name === "phone") {
    await page.keyboard.type("birch-0000-0000-0000");
    await page.waitForTimeout(250); // the button lights up
    if (folder) await page.screenshot({ path: `${folder}/${name}-typed.png` });
    await go(() => page.keyboard.press("Enter"));
    await page.getByRole("alert").waitFor();
    check(new URL(page.url()).pathname === "/open", says("the first page does not try a code"));
  }
  await page.goto(address + "/nowhere");
  await look("lost");
  await page.goto(address + "/a/drawnhills22");
  await look("closed");
  await page.getByLabel("Invite code").fill("birch-0000-0000-0000");
  await page.getByRole("button", { name: "Open album" }).click();
  await page.getByRole("alert").waitFor();
  await page.waitForLoadState(); // over a real network the script comes later than the words
  check(await page.locator("#code:focus").inputValue().catch(() => "") === "birch-0000-0000-0000", says("a wrong code cannot be corrected at once"));
  await look("wrong-code");
  await page.keyboard.type("maple");
  check(await page.locator("#code").inputValue() === "maple", says("a new code is added to the wrong one"));
  if (mac) await visit(name, height, touch, page, says, look, go);
  await context.close();
}
if (mac) {
  // Without scripts everything but the link, the keys and the swipe still works.
  const plain = await (await browser.newContext({ javaScriptEnabled: false })).newPage();
  await plain.goto(`${address}/a/${album}/drawnphoto322`);
  await plain.getByLabel("Invite code").fill(" cedar 7k2m q9x4 ht3b ");
  await plain.getByRole("button", { name: "Open album" }).click();
  await plain.locator(".stage").waitFor();
  check(plain.url().endsWith("/drawnphoto322"), "the code forgets the picture that the link led to");
  await plain.locator("#close").click();
  await plain.locator(".wall a").nth(2).click();
  await plain.locator(".stage").waitFor();
  check((await plain.title()).startsWith("3 of 10"), "without scripts the third picture does not open");

  // An invitation that is taken back shuts an album that is open already, and the pictures with it.
  await mac.invite(album, "drawnspare22", spare);
  const guest = await (await browser.newContext()).newPage();
  await guest.goto(`${address}/open#${spare}`);
  await guest.locator(".wall").waitFor();
  const large = await guest.locator(".cover img").evaluate((e) => e.src);
  await mac.takeBack(album, "drawnspare22");
  check((await guest.goto(large)).status() === 404, "a picture still comes after its invitation was taken back");
  check((await guest.goto(`${address}/a/${album}`)).status() === 403, "an album stays open after its invitation was taken back");
  check((await plain.reload()).status() === 200, "taking one invitation back shuts out the guests of another");
}
await browser.close();
console.log(faults.length ? faults.join("\n") : `All ${done} checks passed.`);
process.exit(faults.length ? 1 : 0);
