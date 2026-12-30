// Stands in for the Mac that publishes: it makes a key, and puts a drawn album online through the door of the site.
//   node web/tests/mac.mjs FILE   writes a new key into FILE and prints its public half, for Publisher__Keys__0__Key
// look.mjs uses the rest. The key is for a site on this computer only.
import { createHash } from "node:crypto";
import { readFile, writeFile } from "node:fs/promises";
import { pathToFileURL } from "node:url";

const curve = { name: "ECDSA", namedCurve: "P-256" };
const checksum = (bytes) => createHash("sha256").update(bytes).digest("hex");
const plain = (code) => code.toUpperCase().replace(/[^A-Z0-9]/g, "").replace(/O/g, "0").replace(/[IL]/g, "1");

export class Mac {
  static async from(file, address) {
    const mac = new Mac(), { secret, open } = JSON.parse(await readFile(file, "utf8"));
    mac.secret = await crypto.subtle.importKey("jwk", secret, curve, false, ["sign"]);
    mac.id = checksum(Buffer.from(open, "base64")).slice(0, 16);
    mac.address = address;
    return mac;
  }

  async sign(bytes) {
    return Buffer.from(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, this.secret, bytes)).toString("base64url");
  }

  async send(method, path, body) {
    const sum = body ? checksum(body) : "", time = String(Math.floor(Date.now() / 1000));
    const signature = await this.sign(Buffer.from(["folium request 1", method, path, sum, time].join("\n")));
    const answer = await fetch(this.address + path, { method, body, headers: { "Folium-Key": this.id, "Folium-Body": sum, "Folium-Time": time, "Folium-Signature": signature } });
    if (!answer.ok) throw new Error(`${method} ${path}: ${answer.status} ${await answer.text()}`);
    return answer;
  }

  /** Adds an entry behind the last one. */
  async enter(entry) {
    const { next } = await (await this.send("GET", "/publish/journal")).json();
    const text = Buffer.from(JSON.stringify({ form: 1, number: next, ...entry }));
    const signature = await this.sign(Buffer.concat([Buffer.from("folium-entry-1\n"), text]));
    await this.send("PUT", `/publish/journal/${next}`, Buffer.from(`folium-entry-1.${this.id}.${text.toString("base64url")}.${signature}`));
  }

  async picture(bytes) {
    await this.send("PUT", "/publish/pictures/" + checksum(bytes), bytes);
    return checksum(bytes);
  }

  invite(album, id, code) {
    return this.enter({ album, kind: "invited", invitation: { id, codeHash: checksum(plain(code)) } });
  }

  takeBack(album, id) {
    return this.enter({ album, kind: "revoked", invitation: { id } });
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const pair = await crypto.subtle.generateKey(curve, true, ["sign", "verify"]);
  const open = Buffer.from(await crypto.subtle.exportKey("spki", pair.publicKey)).toString("base64");
  await writeFile(process.argv[2], JSON.stringify({ secret: await crypto.subtle.exportKey("jwk", pair.privateKey), open }), { flag: "wx", mode: 0o600 });
  console.log(open);
}
