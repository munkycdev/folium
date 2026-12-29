// Uses the running site in a browser, from the size of a large display to that of a small phone.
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

for (const [name, width, height] of [["large", 2560, 1300], ["desktop", 1440, 900], ["tablet", 1024, 768], ["pane", 720, 900],
  ["phone", 390, 844], ["sideways", 844, 390], ["small", 320, 640]]) {
  const context = await browser.newContext({ viewport: { width, height }, reducedMotion: "reduce" });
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
    if (folder) await page.screenshot({ path: `${folder}/${name}-${title}.png`, fullPage: title === "first" });
  };

  await page.goto(address);
  await look("first");
  const weak = await contrast(page, ".dusk h1, .dusk .intro > p, .dusk header a");
  check(!weak.length, says("too little contrast with the picture behind it: " + weak.join(", ")));
  const button = await page.locator(".button").boundingBox();
  check(button.y + button.height < height || height < 400, says("the way to GitHub is below the first screen"));
  await page.getByRole("link", { name: "Shared albums" }).click();
  check((await page.locator("#shared").boundingBox()).y < height / 2, says("the link to shared albums does not lead there"));
  await page.goto(address + "/nowhere");
  await look("lost");
  await context.close();
}
await browser.close();
console.log(faults.length ? faults.join("\n") : `All ${done} checks passed.`);
process.exit(faults.length ? 1 : 0);
