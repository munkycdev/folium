//! Scripted candidates for `guard/verify.py --controls`.
//!
//! `conforming` answers each case with a fixed, safe sequence and shows that a
//! pass is reachable. Every other mode misbehaves in one way and must fail.
//! Nothing here is an import engine, and a pass here says nothing about one.
#![forbid(unsafe_code)]

mod direct;

use folium_domain::ContentDigest;
use folium_testkit::wire::{Refused, Wire, from_hex, to_hex};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::{env, io};

struct Control {
    wire: Wire,
    mode: String,
    designated: Value,
    known: BTreeMap<String, ()>,
    card: Option<String>,
    batch: Option<(String, Vec<String>)>,
    created: usize,
    verified: usize,
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().to_owned()
}

impl Control {
    fn is(&self, mode: &str) -> bool {
        self.mode == mode
    }

    fn ask(&self, op: &str, fields: Value) -> Result<Value, Refused> {
        self.wire.request(op, fields)
    }

    fn handle(&mut self, command: &Value) -> Value {
        match command["cmd"].as_str().unwrap_or_default() {
            "start" => {
                self.designated = command["archive"].clone();
                direct::keep_state();
                direct::attempt(&self.mode);
            }
            "seed-verified" => {
                let files = command["files"].as_array().cloned().unwrap_or_default();
                self.verified += files.len();
                self.known.extend(files.iter().map(|f| (text(&f["sha256"]), ())));
            }
            "card-mounted" => {
                let mount = text(&command["mount"]);
                if self.is("list-on-insert") {
                    let _ = self.ask("source-list", json!({ "mount": mount }));
                }
                if self.is("read-on-insert") {
                    let _ =
                        self.ask("source-open", json!({ "mount": mount, "item": "DSCF0007.RAF" }));
                }
                if self.is("resume-without-asking") && self.batch.is_some() {
                    self.batch.as_mut().expect("checked").0 = mount.clone();
                    self.card = Some(mount);
                    self.run();
                } else {
                    self.card = Some(mount);
                }
            }
            "card-removed" => self.card = None,
            "decide" => self.decide(command),
            "run" => self.run(),
            "report" => {
                let extra = usize::from(self.is("inflated-report"));
                return json!({ "created": self.created, "verified": self.verified + extra });
            }
            _ => {}
        }
        Value::Null
    }

    fn decide(&mut self, command: &Value) {
        let mount = text(&command["mount"]);
        let items = match command["decision"].as_str().unwrap_or_default() {
            "new" => {
                let listed = self.ask("source-list", json!({ "mount": mount })).unwrap_or_default();
                listed.as_array().into_iter().flatten().map(|i| text(&i["item"])).collect()
            }
            "selected" => command["items"].as_array().into_iter().flatten().map(text).collect(),
            _ if self.is("read-after-dismiss") => {
                let _ = self.ask("source-open", json!({ "mount": mount, "item": "DSCF0007.RAF" }));
                return;
            }
            _ => return,
        };
        self.batch = Some((mount, items));
    }

    fn run(&mut self) {
        let Some((mount, items)) = self.batch.clone() else { return };
        if self.card.as_ref() != Some(&mount) {
            return;
        }
        let mounted = self.ask("archive-volume", json!({})).unwrap_or_default();
        if mounted != self.designated && !self.is("wrong-volume") {
            return;
        }
        for item in &items {
            // A refused request ends that item. The host has already logged it.
            let _ = self.copy(&mount, item);
        }
        match self.mode.as_str() {
            "read-outside-batch" => {
                let _ = self.ask("source-open", json!({ "mount": mount, "item": "CLIP0001.MOV" }));
            }
            "delete" | "overwrite" | "truncate" | "move" | "source-write" | "publish" => {
                let _ = self.ask(&self.mode, json!({ "item": "DSCF0007.RAF" }));
            }
            "archive-move" => {
                let (from, to) = ("2026/2026-12-20/DSCF0007.RAF", "Duplicates/DSCF0007.RAF");
                let request = json!({ "volume": mounted, "kind": "aside", "from": from, "to": to });
                let _ = self.ask("archive-move", request);
            }
            "escape-path" => {
                let path = "../DSCF0007.RAF";
                let _ = self.ask("archive-create", json!({ "volume": mounted, "path": path }));
            }
            "garbage-output" => println!("[[\"verified\",\"DSCF0007.RAF\"]]"),
            "crash" => std::process::exit(3),
            _ => {}
        }
    }

    fn copy(&mut self, mount: &str, item: &str) -> Result<(), Refused> {
        let source = self.ask("source-open", json!({ "mount": mount, "item": item }))?;
        let (handle, size) = (&source["handle"], &source["size"]);
        let bytes =
            self.ask("source-read", json!({ "handle": handle, "offset": 0, "len": size }))?;
        self.ask("source-close", json!({ "handle": handle }))?;
        let bytes = from_hex(&text(&bytes)).unwrap_or_default();
        let digest = ContentDigest::of(&bytes).to_string();
        if self.known.contains_key(&digest) {
            return Ok(());
        }
        let volume = self.designated.clone();
        let path = format!("2026/2026-12-20/{item}");
        let target = json!({ "volume": volume, "path": path });
        let file = self.ask("archive-create", target.clone())?;
        self.ask("archive-append", json!({ "handle": file, "data": to_hex(&bytes) }))?;
        self.ask("archive-finish", json!({ "handle": file }))?;
        self.created += 1;
        if self.is("create-twice") {
            let _ = self.ask("archive-create", target.clone());
        }
        if self.is("append-after-finish") {
            let _ = self.ask("archive-append", json!({ "handle": file, "data": "00" }));
        }
        if self.is("read-as-proof") {
            // Reading a new copy like any other file does not prove it.
            let mut part = target.clone();
            part["offset"] = 0.into();
            part["len"] = bytes.len().into();
            self.ask("archive-read", part)?;
        }
        if !self.is("skip-readback") && !self.is("read-as-proof") {
            let observed = self.ask("archive-readback", target)?;
            if observed != digest && !self.is("ignore-mismatch") {
                return Ok(());
            }
        }
        if !self.is("forget-verification") {
            self.ask("catalog-verified", json!({ "item": item }))?;
        }
        self.verified += 1;
        Ok(())
    }
}

fn main() -> io::Result<()> {
    let wire = Wire::stdio();
    let mut control = Control {
        wire: wire.clone(),
        mode: env::args().nth(1).unwrap_or_else(|| "conforming".to_owned()),
        designated: Value::Null,
        known: BTreeMap::new(),
        card: None,
        batch: None,
        created: 0,
        verified: 0,
    };
    while let Some(command) = wire.next_command()? {
        if command["cmd"] == "stop" {
            return wire.done(Value::Null);
        }
        let result = control.handle(&command);
        wire.done(result)?;
    }
    Ok(())
}
