//! Synthetic Apple Photos, Google Photos and OneDrive.
//!
//! Each behaves the way its service is documented to: a drive pages through its
//! listing and then reports changes against a cursor that can expire, and an
//! export arrives in deliveries that can be partial. Like real services they
//! have no operation here that writes, moves or removes anything of Folium's.

use crate::library::{clip, photo};
use crate::synthetic::copy_part;
use folium_domain::ItemId;
use folium_engine::feeds::{
    DeliveryPart, FeedChange, FeedEntry, FeedError, FeedId, FeedPage, FeedSource,
};
use folium_engine::ports::{Revision, SourceEntry, SourceError, SourceStream};
use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

/// A file at a service.
#[derive(Clone, Debug)]
pub struct RemoteFile {
    /// The service's own name for it.
    pub remote: String,
    /// Path to show.
    pub path: String,
    /// Content.
    pub bytes: Vec<u8>,
    /// Modification time.
    pub modified: i64,
    /// Local capture time, if the service states one.
    pub captured: Option<String>,
    /// The path of the motion that the service says belongs to this still.
    pub motion: Option<String>,
    /// Text of a sidecar.
    pub sidecar: Option<String>,
    /// Why the service gives only a reduced version.
    pub reduced: Option<String>,
}

impl RemoteFile {
    /// A file with a stable identity of its own.
    pub fn new(path: &str, bytes: &[u8]) -> Self {
        Self {
            remote: format!("id-{path}"),
            path: path.to_owned(),
            bytes: bytes.to_vec(),
            modified: 1,
            captured: Some("2026-12-20T09:30:00".to_owned()),
            motion: None,
            sidecar: None,
            reduced: None,
        }
    }

    /// Says which motion belongs to this still.
    #[must_use]
    pub fn with_motion(mut self, path: &str) -> Self {
        self.motion = Some(path.to_owned());
        self
    }

    fn revision(&self) -> Revision {
        Revision { size: self.bytes.len() as u64, modified: self.modified }
    }

    fn change(&self) -> FeedChange {
        let entry = FeedEntry {
            remote: self.remote.clone(),
            path: ItemId::new(&*self.path),
            revision: self.revision(),
            captured: self.captured.as_deref().and_then(|t| t.parse().ok()),
            companion: self.motion.as_deref().map(ItemId::new),
            provenance: self.sidecar.clone(),
        };
        match &self.reduced {
            Some(why) => FeedChange::Withheld(entry, why.clone()),
            None => FeedChange::Present(entry),
        }
    }
}

/// One arrival from an export service or a picker.
#[derive(Clone, Debug, Default)]
struct Delivery {
    part: Option<DeliveryPart>,
    files: Vec<String>,
}

#[derive(Default)]
struct Service {
    files: BTreeMap<String, RemoteFile>,
    /// The remote names of a drive's changes, in order.
    log: Vec<String>,
    deliveries: Vec<Delivery>,
    exports: bool,
    page_size: usize,
    /// Cursors of an earlier epoch are refused.
    epoch: u32,
    out_of_reach: Option<String>,
    /// Goes out of reach in place of the request after this many more.
    drop_after: Option<usize>,
    /// Requests of any kind, for finding a point to interrupt.
    requests: usize,
}

impl Service {
    fn answer(&mut self) -> Result<(), String> {
        self.requests += 1;
        match self.drop_after {
            Some(0) => {
                self.drop_after = None;
                self.out_of_reach = Some("the connection was lost".to_owned());
            }
            Some(left) => self.drop_after = Some(left - 1),
            None => {}
        }
        self.out_of_reach.clone().map_or(Ok(()), Err)
    }

    fn changes(&self, remotes: impl Iterator<Item = String>) -> Vec<FeedChange> {
        remotes
            .map(|remote| match self.files.get(&remote) {
                Some(file) => file.change(),
                None => FeedChange::Gone(remote),
            })
            .collect()
    }

    /// `list:epoch:log:last` walks the whole drive, then `delta:epoch:log` follows
    /// what changed since that walk began.
    fn drive_page(&self, cursor: Option<&str>) -> Result<FeedPage, FeedError> {
        let top = format!("list:{}:{}:", self.epoch, self.log.len());
        let parts: Vec<&str> = cursor.unwrap_or(&top).splitn(4, ':').collect();
        let number = |at: usize| parts.get(at).and_then(|n| n.parse::<usize>().ok()).unwrap_or(0);
        if number(1) != self.epoch as usize {
            return Err(FeedError::CursorExpired);
        }
        let (epoch, log) = (self.epoch, number(2));
        if let ["list", _, _, last] = parts[..] {
            let mut left = self.files.keys().filter(|remote| remote.as_str() > last);
            let page: Vec<String> = left.by_ref().take(self.page_size).cloned().collect();
            let more = left.next().is_some();
            let cursor = match page.last() {
                Some(last) if more => format!("list:{epoch}:{log}:{last}"),
                _ => format!("delta:{epoch}:{log}"),
            };
            let changes = self.changes(page.into_iter());
            return Ok(FeedPage { changes, parts: Vec::new(), cursor, more });
        }
        let page: Vec<String> = self.log.iter().skip(log).take(self.page_size).cloned().collect();
        let next = log + page.len();
        Ok(FeedPage {
            changes: self.changes(page.into_iter()),
            parts: Vec::new(),
            cursor: format!("delta:{epoch}:{next}"),
            more: next < self.log.len(),
        })
    }

    fn delivery_page(&self, cursor: Option<&str>) -> FeedPage {
        let done = cursor.and_then(|c| c.parse::<usize>().ok()).unwrap_or(0);
        let Some(delivery) = self.deliveries.get(done) else {
            return FeedPage { cursor: done.to_string(), ..FeedPage::default() };
        };
        FeedPage {
            changes: self.changes(delivery.files.iter().cloned()),
            parts: delivery.part.iter().cloned().collect(),
            cursor: (done + 1).to_string(),
            more: done + 1 < self.deliveries.len(),
        }
    }
}

/// A shared handle to every synthetic service.
#[derive(Clone, Default)]
pub struct SyntheticServices(Arc<Mutex<BTreeMap<FeedId, Service>>>);

impl SyntheticServices {
    fn all(&self) -> MutexGuard<'_, BTreeMap<FeedId, Service>> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn with<T>(&self, feed: &FeedId, change: impl FnOnce(&mut Service) -> T) -> T {
        change(self.all().entry(feed.clone()).or_default())
    }

    /// Opens a drive that lists this many files or changes in a page.
    pub fn open_drive(&self, feed: &FeedId, page_size: usize) {
        self.with(feed, |service| service.page_size = page_size);
    }

    /// Opens a folder where exports or selections arrive.
    pub fn open_exports(&self, feed: &FeedId) {
        self.with(feed, |service| service.exports = true);
    }

    /// The user adds a file to the drive, or changes, renames or moves one.
    pub fn put(&self, feed: &FeedId, file: RemoteFile) {
        self.with(feed, |service| {
            service.log.push(file.remote.clone());
            service.files.insert(file.remote.clone(), file);
        });
    }

    /// The user takes a file off the drive. Returns it so that it can come back.
    pub fn withdraw(&self, feed: &FeedId, path: &str) -> Option<RemoteFile> {
        self.with(feed, |service| {
            let file = service.files.values().find(|f| f.path == path)?.clone();
            service.log.push(file.remote.clone());
            service.files.remove(&file.remote)
        })
    }

    /// An export or a selection arrives, perhaps as one part of several.
    pub fn deliver(&self, feed: &FeedId, part: Option<(&str, u32, u32)>, files: Vec<RemoteFile>) {
        self.with(feed, |service| {
            let part =
                part.map(|(name, part, of)| DeliveryPart { delivery: name.to_owned(), part, of });
            let names = files.iter().map(|f| f.remote.clone()).collect();
            service.files.extend(files.into_iter().map(|f| (f.remote.clone(), f)));
            service.deliveries.push(Delivery { part, files: names });
        });
    }

    /// The service stops accepting the cursors it gave out.
    pub fn expire_cursors(&self, feed: &FeedId) {
        self.with(feed, |service| service.epoch += 1);
    }

    /// The service cannot be used, with its reason, or can be used again.
    pub fn out_of_reach(&self, feed: &FeedId, why: Option<&str>) {
        self.with(feed, |service| service.out_of_reach = why.map(str::to_owned));
    }

    /// The connection is lost in place of the request after this many more.
    pub fn drop_after(&self, feed: &FeedId, requests: usize) {
        self.with(feed, |service| service.drop_after = Some(requests));
    }

    /// How many requests a service has had.
    pub fn requests(&self, feed: &FeedId) -> usize {
        self.with(feed, |service| service.requests)
    }
}

/// Sample accounts for the app's preview, each with a gap that a real one could
/// have. `fill_sample_gaps` closes the gaps.
pub fn open_sample_services(services: &SyntheticServices, [apple, google, drive]: &[FeedId; 3]) {
    let picture = |path: &str, number: u32, day: &str| {
        let time = format!("{day}T18:{:02}:00", number % 60);
        RemoteFile { captured: None, ..RemoteFile::new(path, &photo(number, Some(&time))) }
    };
    services.open_exports(apple);
    services.open_exports(google);
    services.open_drive(drive, 4);
    let evening = |n: u32| picture(&format!("IMG_{n}.JPG"), n, "2026-08-02");
    let mut first: Vec<_> = (8101..8106).map(evening).collect();
    first[0] = first[0].clone().with_motion("IMG_8101.MOV");
    services.deliver(apple, None, first);
    for part in [1, 3] {
        let files = (0..4).map(|n| {
            let number = 8200 + part * 10 + n;
            picture(&format!("Takeout/PXL_{number}.jpg"), number, "2026-06-14")
        });
        services.deliver(google, Some(("takeout-20261220", part, 3)), files.collect());
    }
    // One photo is with two services. Its content is archived once.
    services.put(drive, RemoteFile { remote: "shared".into(), ..evening(8102) });
    for number in 8301..8312 {
        services.put(drive, picture(&format!("Pictures/P{number}.jpg"), number, "2026-04-11"));
    }
    services.drop_after(drive, 2);
}

/// The missing motion and part arrive, and the drive can be reached again.
pub fn fill_sample_gaps(services: &SyntheticServices, [apple, google, drive]: &[FeedId; 3]) {
    let motion = RemoteFile::new("IMG_8101.MOV", &clip("2026-08-02T18:01:00"));
    services.deliver(apple, None, vec![motion]);
    let picture = RemoteFile::new("Takeout/PXL_8220.jpg", &photo(8220, None));
    services.deliver(google, Some(("takeout-20261220", 2, 3)), vec![picture]);
    services.out_of_reach(drive, None);
}

/// A file of the time after the archive drive got its photos.
fn late(path: &str, number: u32) -> RemoteFile {
    let time = format!("2026-11-07T15:{:02}:00", number % 60);
    let path = format!("Pictures/{path}");
    RemoteFile {
        captured: Some(time.clone()),
        ..RemoteFile::new(&path, &photo(number, Some(&time)))
    }
}

/// Files that a source loses before they are archived. The first is a photo of its own.
pub fn deleted_files() -> Vec<RemoteFile> {
    vec![
        late("Bridge.jpg", 8401),
        late("Market.jpg", 8402),
        late("Lake.RAF", 8403),
        RemoteFile { captured: late("Lake.RAF", 8403).captured, ..late("Lake.JPG", 8404) },
    ]
}

/// A newer version of one of them.
pub fn edited_file() -> RemoteFile {
    RemoteFile { modified: 2, ..late("Market.jpg", 8405) }
}

/// One that nobody has read.
pub fn unread_file() -> RemoteFile {
    late("Ferry.jpg", 8406)
}

/// An open file at a service.
pub struct RemoteStream {
    services: SyntheticServices,
    feed: FeedId,
    bytes: Vec<u8>,
}

impl SourceStream for RemoteStream {
    fn read_at(&mut self, offset: u64, buffer: &mut [u8]) -> Result<usize, SourceError> {
        self.services.with(&self.feed, Service::answer).map_err(|_| SourceError::Gone)?;
        Ok(copy_part(&self.bytes, offset, buffer))
    }
}

impl FeedSource for SyntheticServices {
    type Stream = RemoteStream;

    fn page(&mut self, feed: &FeedId, cursor: Option<&str>) -> Result<FeedPage, FeedError> {
        self.with(feed, |service| {
            service.answer().map_err(FeedError::Unavailable)?;
            if service.exports {
                Ok(service.delivery_page(cursor))
            } else {
                service.drive_page(cursor)
            }
        })
    }

    fn open(
        &mut self,
        feed: &FeedId,
        remote: &str,
    ) -> Result<(SourceEntry, RemoteStream), SourceError> {
        let file = self.with(feed, |service| {
            service.answer().map_err(|_| SourceError::Gone)?;
            service.files.get(remote).cloned().ok_or(SourceError::NotFound)
        })?;
        let entry = SourceEntry {
            item: ItemId::new(&*file.path),
            revision: file.revision(),
            captured: file.captured.as_deref().and_then(|t| t.parse().ok()),
        };
        let stream = RemoteStream { services: self.clone(), feed: feed.clone(), bytes: file.bytes };
        Ok((entry, stream))
    }
}
