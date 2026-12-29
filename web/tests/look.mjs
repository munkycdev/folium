// Uses the running site in a browser, at the size of a desktop, a pane and a phone.
//   dotnet publish web/src/Folium.Web -o OUT, and start OUT/Folium.Web.dll in that folder
//   node web/tests/look.mjs [ADDRESS] [FOLDER FOR PICTURES]
// Needs playwright or playwright-core. CHROME names a browser that is installed already.
import { createRequire } from "node:module";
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
      clip: { x: box.x, y: box.y, width: box.width, height: box.height } };
  }));
  await page.evaluate((s) => document.querySelectorAll(s).forEach((e) => { e.style.opacity = 0; }), selector);
  const weak = [];
  for (const word of words) {
    const drawn = (await page.screenshot({ clip: word.clip })).toString("base64");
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

for (const [name, width, height, touch] of [["desktop", 1440, 900, false], ["pane", 720, 900, false], ["phone", 390, 844, true]]) {
  const context = await browser.newContext({ viewport: { width, height }, hasTouch: touch, reducedMotion: "reduce" });
  const page = await context.newPage();
  page.setDefaultTimeout(8000);
  const says = (text) => `${name}: ${text}`;
  page.on("console", (m) => { if (m.type() === "error" && !m.text().startsWith("Failed to load resource")) faults.push(says("console: " + m.text())); });
  // A closed album and a wrong code answer with an error on purpose. Nothing on a page may.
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
    if (folder) await page.screenshot({ path: `${folder}/${name}-${title}.png`, fullPage: title === "first" });
  };

  // Does something that leads to another page, and waits until it is there.
  const go = async (act) => {
    const from = page.url();
    await act();
    await page.waitForURL((url) => url.href !== from);
  };

  await page.goto(address);
  await look("first");
  const field = await page.getByLabel("Have an invite code?").boundingBox();
  check(field.y + field.height < height, says("the field for a code is below the first screen"));

  const weak = await contrast(page, ".dusk h1, .dusk .intro > p, .dusk label, .dusk .sample, .dusk header a");
  check(!weak.length, says("too little contrast with the picture behind it: " + weak.join(", ")));

  await page.getByLabel("Have an invite code?").fill("birch-000");
  await page.getByRole("button", { name: "Open album" }).click();
  check(await page.getByRole("alert").isVisible(), says("a wrong code is not explained"));
  check(await page.locator("#code:focus").inputValue().catch(() => "") === "birch-000", says("a wrong code cannot be corrected at once"));
  await look("wrong-code");
  await page.keyboard.type("maple-000");
  check(await page.locator("#code").inputValue() === "maple-000", says("a new code is added to the wrong one"));
  await page.goto(address + "/a/evenings-in-the-hills");
  await look("closed");

  await page.getByLabel("Have an invite code?").fill("cedar-482");
  await page.keyboard.press("Enter");
  await page.locator(".wall").waitFor(); // the address was the same before
  await look("album");
  if (folder) await page.screenshot({ path: `${folder}/${name}-album-whole.png`, fullPage: true });
  const flat = await page.locator(".tall").evaluateAll((all) => all.filter((e) => e.offsetHeight < 1.2 * e.offsetWidth).length);
  check(!flat, says(`${flat} upright pictures are not shown upright`));
  const widths = await page.locator(".wall li").evaluateAll((all) => new Set(all.map((e) => Math.round(e.offsetWidth))).size);
  check(widths === 1, says("the pictures of the album have different widths"));
  const album = page.url();

  await go(() => page.locator(".wall a").first().click());
  await look("photo");
  const first = page.url();
  check(await page.locator("#before").count() === 0, says("the first picture has one before it"));
  await go(() => page.keyboard.press("ArrowRight"));
  await go(() => page.keyboard.press("ArrowLeft"));
  check(page.url() === first, says("the arrow keys do not lead there and back"));
  if (touch) {
    const swipe = (from, to) => page.evaluate(([a, b]) => {
      const at = (x) => new Touch({ identifier: 1, target: document.body, clientX: x, clientY: 400 });
      document.body.dispatchEvent(new TouchEvent("touchstart", { bubbles: true, touches: [at(a)], changedTouches: [at(a)] }));
      document.body.dispatchEvent(new TouchEvent("touchend", { bubbles: true, touches: [], changedTouches: [at(b)] }));
    }, [from, to]);
    await go(() => swipe(320, 80));
  }
  let pictures = 1;
  await page.goto(first);
  while (await page.locator("#after").count()) {
    await go(() => page.locator("#after").click());
    pictures++;
  }
  check(pictures === 10, says(`${pictures} of 10 pictures can be reached with Next`));
  await page.goto(first);
  await page.locator("#after").focus();
  for (const n of [2, 3]) {
    await go(() => page.keyboard.press("Enter"));
    check(await page.locator("#after:focus").count() === 1, says("Next loses the focus of the keyboard"));
    check((await page.title()).startsWith(`${n} of 10`), says("the title does not say which picture it is"));
  }
  await page.locator("#close").focus();
  await go(() => page.keyboard.press("Enter"));
  await go(() => page.locator(".wall a").first().click());
  check(await page.locator("#close:focus").count() === 0, says("the way out has the focus when a picture opens"));
  await go(() => page.keyboard.press("Escape"));
  check(page.url().startsWith(album + "#"), says("Escape does not lead back to the album"));
  await page.goto(album);
  await go(() => page.locator(".wall a").first().click());
  for (let n = 0; n < 3; n++) await go(() => page.locator("#after").click());
  await go(() => page.goBack());
  check(page.url() === album, says("Back goes through every picture instead of to the album"));
  await context.close();
}

// Without scripts everything but the keys and the swipe still works.
const plain = await browser.newContext({ javaScriptEnabled: false });
const page = await plain.newPage();
await page.goto(address + "/a/evenings-in-the-hills/k8vse");
await page.getByRole("button", { name: "CEDAR-482" }).click();
check(page.url().endsWith("/k8vse"), "the sample code forgets the picture that the link led to");
await page.goto(address);
await page.getByRole("button", { name: "Open the sample album" }).click();
await page.locator(".wall a").nth(2).click();
await page.waitForURL("**/a/*/*");
check(/3 of 10/.test(await page.content()), "without scripts: the third picture does not open");
await browser.close();
console.log(faults.length ? faults.join("\n") : `All ${done} checks passed.`);
process.exit(faults.length ? 1 : 0);
