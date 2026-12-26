//! The real engine and catalog, driven by the guard (`guard/PROTOCOL.md`).
//!
//! `answer`, `summary` and `retry` extend the protocol for the scenarios in `scenarios/`.
#![forbid(unsafe_code)]

use folium_catalog::{KnownCopy, SqliteCatalog};
use folium_domain::{ArchivePath, CardId, ItemId, MountId, Standing, VolumeId};
use folium_engine::inventory::read_rest;
use folium_engine::{Decision, Engine, Step};
use folium_testkit::remote::{RemoteArchive, RemoteCards};
use folium_testkit::wire::Wire;
use serde_json::{Value, json};
use std::error::Error;
use std::{env, path::Path};

type Reply = Result<Value, Box<dyn Error>>;
type HeadlessEngine = Engine<RemoteCards, RemoteArchive, SqliteCatalog>;

struct Session {
    engine: HeadlessEngine,
    card: Option<CardId>,
    wire: Wire,
}

fn text<'a>(command: &'a Value, field: &str) -> Result<&'a str, String> {
    command[field].as_str().ok_or_else(|| format!("missing field: {field}"))
}

fn start(wire: &Wire, command: &Value) -> Result<Session, Box<dyn Error>> {
    let state = env::var("FOLIUM_STATE_DIR")?;
    let mut catalog = SqliteCatalog::open(&Path::new(&state).join("catalog.db"))?;
    let notices = wire.clone();
    catalog.on_verified(move |item| {
        let _ = notices.request("catalog-verified", json!({ "item": item.as_str() }));
    });
    let chunk = usize::try_from(command["chunk"].as_u64().unwrap_or(1 << 20))?;
    let designated = VolumeId::new(text(command, "archive")?);
    let (cards, archive) = (RemoteCards(wire.clone()), RemoteArchive(wire.clone()));
    let engine = Engine::new(cards, archive, catalog, designated, chunk);
    Ok(Session { engine, card: None, wire: wire.clone() })
}

fn known_copies(command: &Value) -> Result<Vec<KnownCopy>, Box<dyn Error>> {
    let files = command["files"].as_array().map(Vec::as_slice).unwrap_or_default();
    files
        .iter()
        .map(|f| {
            Ok(KnownCopy {
                path: ArchivePath::new(text(f, "path")?)?,
                size: f["size"].as_u64().ok_or("missing field: size")?,
                digest: text(f, "sha256")?.parse()?,
            })
        })
        .collect()
}

fn find_moves(engine: &HeadlessEngine, kind: &str) -> Reply {
    let volume = engine.designated();
    if kind == "dated" {
        let undated = engine.catalog().undated(volume)?;
        let found = undated.into_iter().filter_map(|photo| {
            let (day, _) = photo.found?;
            Some(json!({ "paths": photo.paths, "day": day.to_string() }))
        });
        return Ok(found.collect());
    }
    let groups = engine.catalog().duplicates(volume)?.groups;
    let found = groups.into_iter().map(|group| {
        let others: Vec<_> = group.others.into_iter().map(|file| file.path).collect();
        json!({ "stays": group.stays.path, "paths": others })
    });
    Ok(found.collect())
}

fn approve_moves(engine: &mut HeadlessEngine, command: &Value) -> Result<(), Box<dyn Error>> {
    let volume = engine.designated().clone();
    let files = command["files"].as_array().ok_or("missing field: files")?;
    let asked = |path: &str| files.iter().find(|file| file["path"] == path);
    let units = if text(command, "kind")? == "aside" {
        let groups = engine.catalog().duplicates(&volume)?.groups;
        let offered = groups.into_iter().flat_map(|group| group.others);
        let copies: Vec<_> = offered.filter(|f| asked(&f.path).is_some()).map(|f| f.copy).collect();
        engine.catalog().aside_units(&volume, &copies)?
    } else {
        let undated = engine.catalog().undated(&volume)?;
        if command["typed"] == true {
            for photo in undated {
                if let Some(file) = photo.paths.iter().find_map(|path| asked(path)) {
                    let day = text(file, "day")?.parse()?;
                    engine.catalog_mut().date_photos(&volume, &[photo.capture], day, None)?;
                    engine.asked_for_moves();
                }
            }
            return Ok(());
        }
        let wanted: Vec<_> = undated
            .into_iter()
            .filter(|photo| photo.paths.iter().any(|path| asked(path).is_some()))
            .filter_map(|photo| Some((photo.capture, photo.found?.0)))
            .collect();
        engine.catalog_mut().dated_units(&volume, &wanted)?
    };
    engine.approve_moves(units);
    Ok(())
}

impl Session {
    fn handle(&mut self, command: &Value) -> Reply {
        let engine = &mut self.engine;
        let mount = || text(command, "mount").map(MountId::new);
        match text(command, "cmd")? {
            "seed-verified" => {
                let volume = VolumeId::new(text(command, "volume")?);
                engine.catalog_mut().record_verified(&volume, &known_copies(command)?)?;
            }
            "archive-mounted" | "archive-unmounted" => engine.archive_changed(),
            "card-mounted" => {
                let card = CardId::new(text(command, "card")?);
                engine.card_mounted(mount()?, card.clone(), text(command, "label")?.to_owned())?;
                self.card = Some(card);
            }
            "card-removed" => engine.card_removed(&mount()?)?,
            // Assistance is optional help. ADR 007 gives it no say in an import,
            // so the engine has nowhere to receive it.
            "assistance" => {}
            "pick" => {
                let items = engine.open_picker(&mount()?)?;
                let names: Vec<_> = items.iter().map(|e| e.item.as_str()).collect();
                return Ok(json!({ "items": names }));
            }
            // Looks into a file for the picker, as the app does to show it.
            "look" => {
                let item = ItemId::new(text(command, "item")?);
                let facts = engine.facts_for_picker(&mount()?, &item);
                let facts = facts.map_err(|error| format!("{error:?}"))?;
                return Ok(json!({ "captured": facts.captured.map(|time| time.to_string()) }));
            }
            "pick-cancel" => engine.close_picker(&mount()?),
            "decide" => {
                let decision = match text(command, "decision")? {
                    "dismiss" => Decision::NotNow,
                    "new" => Decision::ImportNew,
                    "resume" => Decision::Resume,
                    "selected" => {
                        let items = command["items"].as_array().ok_or("missing field: items")?;
                        let ids = items.iter().filter_map(Value::as_str).map(ItemId::new);
                        Decision::ImportSelected(ids.collect())
                    }
                    other => return Err(format!("unknown decision: {other}").into()),
                };
                engine.decide(&mount()?, decision)?;
            }
            "answer" => {
                if let Some(question) = engine.question() {
                    engine.answer(question)?;
                }
            }
            // Only what is offered: a file that is asked for and not offered stays, and says so.
            "find-moves" => return find_moves(engine, text(command, "kind")?),
            "move" => approve_moves(engine, command)?,
            "put-back" => {
                let volume = engine.designated().clone();
                let files = command["files"].as_array().ok_or("missing field: files")?;
                let mut made = engine.catalog().made_moves(&volume)?;
                made.retain(|made| files.iter().any(|path| *path == *made.to));
                let ids: Vec<_> = made.iter().map(|made| made.id).collect();
                let units = engine.catalog().back_units(&volume, &ids)?;
                engine.approve_moves(units);
            }
            "moves" => {
                let (left, report) = engine.moves();
                let stayed: Vec<_> =
                    report.left.iter().map(|(p, why)| json!([p, format!("{why:?}")])).collect();
                let (volume, catalog) = (engine.designated(), engine.catalog());
                let aside = catalog.aside_report(volume)?;
                return Ok(json!({
                    "verified": catalog.coverage(volume)?.verified,
                    "aside": [aside.files, aside.proven, aside.only.len(), aside.unread.len()],
                    "waiting": left, "moved": report.moved, "left": stayed,
                    "damaged": report.damaged
                }));
            }
            // What the app does while nothing else is to be done.
            "read-drive" => {
                if let Some(look) = engine.look_to_read() {
                    let (volume, wire) = (engine.designated().clone(), self.wire.clone());
                    let mut drive = RemoteArchive(wire);
                    read_rest(&mut drive, engine.catalog_mut(), &volume, look, || false)?;
                    engine.drive_was_read()?;
                }
            }
            "cancel" => engine.cancel(&mount()?)?,
            "retry" => return Ok(json!({ "retried": engine.retry(&mount()?)? })),
            "run" => {
                let mut left = command["steps"].as_u64().unwrap_or(u64::MAX);
                while left > 0 {
                    if let Step::Idle(waiting) = engine.step()? {
                        return Ok(json!({ "waiting": format!("{waiting:?}") }));
                    }
                    left -= 1;
                }
            }
            "report" => {
                let summary = match &self.card {
                    Some(card) => engine.summary(card)?.unwrap_or_default(),
                    None => Default::default(),
                };
                return Ok(json!({ "created": summary.created, "verified": summary.verified() }));
            }
            "summary" => return self.summary(),
            other => return Err(format!("unknown command: {other}").into()),
        }
        Ok(Value::Null)
    }

    fn summary(&self) -> Reply {
        let prompts: Vec<_> = self
            .engine
            .prompts()?
            .into_iter()
            .map(|p| {
                let standing = match p.standing {
                    Standing::Asking => "asking",
                    Standing::LeftAlone => "left-alone",
                    Standing::Approved(_) => "approved",
                };
                json!({ "mount": p.mount.as_str(), "standing": standing, "resumable": p.resumable })
            })
            .collect();
        let card = self.card.as_ref().ok_or("no card yet")?;
        let Some(s) = self.engine.summary(card)? else {
            return Ok(json!({ "prompts": prompts, "batch": null }));
        };
        let attention: Vec<_> =
            s.attention.iter().map(|(i, why)| json!([i.as_str(), format!("{why:?}")])).collect();
        let unrecognised: Vec<_> = s.unrecognised.iter().map(ItemId::as_str).collect();
        Ok(json!({ "prompts": prompts, "batch": {
            "files": s.files, "created": s.created, "copied": s.copied,
            "already_archived": s.already_archived, "verified": s.verified(),
            "pending": s.pending, "unverified": s.unverified, "attention": attention,
            "unrecognised": unrecognised, "undated": s.undated, "complete": s.complete(),
            "pairs": s.shoot.raw_image_pairs, "videos": s.shoot.videos,
        }}))
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let wire = Wire::stdio();
    let mut session = None;
    while let Some(command) = wire.next_command()? {
        if command["cmd"] == "stop" {
            drop(session);
            wire.done(Value::Null)?;
            return Ok(());
        }
        let reply = match (&mut session, command["cmd"].as_str()) {
            (None, Some("start")) => start(&wire, &command).map(|s| {
                session = Some(s);
                Value::Null
            }),
            (None, _) => Err("not started".into()),
            (Some(session), _) => session.handle(&command),
        };
        wire.done(reply.unwrap_or_else(|e| json!({ "error": e.to_string() })))?;
    }
    Ok(())
}
