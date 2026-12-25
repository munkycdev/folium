//! Connected sources: what each one covered, and what it left out.

use crate::{ARCHIVE, Folium, FoliumError, Problem, count, refused};
use folium_catalog::Provider;
use folium_domain::VolumeId;
use folium_engine::feeds::{FeedId, FeedScope, FeedStore};
use folium_testkit::providers::{fill_sample_gaps, open_sample_services};

/// Something a source did not provide, or that did not reach the archive.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SourceGap {
    /// A Live Photo came without its motion.
    MotionMissing {
        /// The path of the still.
        name: String,
    },
    /// Parts of a delivery.
    PartsMissing {
        /// The delivery's name.
        delivery: String,
        /// The parts that have not arrived.
        parts: Vec<u32>,
        /// How many there should be.
        of: u32,
    },
    /// The source gives only a reduced version.
    OriginalWithheld {
        /// Its path.
        name: String,
        /// The source's reason.
        reason: String,
    },
    /// Files that are not fetched, because Folium does not know their type.
    TypesUnknown {
        /// Their paths.
        names: Vec<String>,
    },
    /// The file stopped on its way.
    Stopped {
        /// Its path.
        name: String,
        /// Why.
        problem: Problem,
    },
}

/// The account of one source. Its coverage and the state of the archive are
/// separate facts.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SourceReport {
    /// Identifies the source.
    pub id: String,
    /// Name to show.
    pub label: String,
    /// Whether it lists everything it holds. An export or a selection never does.
    pub lists_everything: bool,
    /// Whether Folium still follows it.
    pub connected: bool,
    /// Whether part of its listing is still to be read.
    pub listing: bool,
    /// Seconds since 1970 when a listing last reached its end.
    pub checked_at: Option<i64>,
    /// Why it cannot be used now.
    pub failure: Option<String>,
    /// Files it holds, as far as it said.
    pub files: u64,
    /// How many of those the archive holds with matching content.
    pub verified: u64,
    /// Files it held before.
    pub gone: u64,
    /// Files waiting to be copied.
    pub waiting: u64,
    /// What is missing.
    pub gaps: Vec<SourceGap>,
}

fn sample_feeds() -> [FeedId; 3] {
    ["apple-photos:sample", "google-photos:sample", "onedrive:sample"].map(|id| FeedId(id.into()))
}

#[uniffi::export]
impl Folium {
    /// Every source that was ever connected.
    pub fn source_reports(&self) -> Result<Vec<SourceReport>, FoliumError> {
        let engine = self.engine();
        let reports = engine.catalog().feed_reports(&VolumeId::new(ARCHIVE)).map_err(refused)?;
        Ok(reports
            .into_iter()
            .map(|report| {
                let parts = report.parts_missing.into_iter().map(|missing| {
                    let (delivery, parts, of) = (missing.delivery, missing.parts, missing.of);
                    SourceGap::PartsMissing { delivery, parts, of }
                });
                let motions = report.motions_missing.into_iter();
                let withheld = report.withheld.into_iter();
                let stopped = report.attention.into_iter();
                let names = report.unrecognised;
                let unknown = (!names.is_empty()).then_some(SourceGap::TypesUnknown { names });
                SourceReport {
                    gaps: parts
                        .chain(motions.map(|name| SourceGap::MotionMissing { name }))
                        .chain(
                            withheld
                                .map(|(name, reason)| SourceGap::OriginalWithheld { name, reason }),
                        )
                        .chain(
                            stopped.map(|(name, why)| SourceGap::Stopped {
                                name,
                                problem: why.into(),
                            }),
                        )
                        .chain(unknown)
                        .collect(),
                    id: report.feed.0,
                    label: report.label,
                    lists_everything: report.scope == FeedScope::Whole,
                    connected: report.connected,
                    listing: report.listing,
                    checked_at: report.checked_at,
                    failure: report.failure,
                    files: report.files,
                    verified: report.verified,
                    gone: report.gone,
                    waiting: report.waiting,
                }
            })
            .collect())
    }

    /// Asks every connected source for news. Follow with `work`.
    pub fn check_sources(&self) -> Result<(), FoliumError> {
        let mut engine = self.engine();
        engine.archive_changed();
        engine.catalog_mut().check_feeds().map_err(refused)
    }

    /// Lets a source's failed files be tried again. Follow with `work`.
    pub fn retry_source(&self, id: String) -> Result<u32, FoliumError> {
        let mut engine = self.engine();
        // Room may have been made, and a copy may only need another reading.
        engine.archive_changed();
        engine.catalog_mut().retry_feed(&FeedId(id)).map(count).map_err(refused)
    }

    /// Synthetic: connects the three sample accounts.
    pub fn simulate_sources(&self) -> Result<(), FoliumError> {
        let feeds = sample_feeds();
        let mut engine = self.engine();
        if !engine.catalog().feed_reports(&VolumeId::new(ARCHIVE)).map_err(refused)?.is_empty() {
            return Ok(());
        }
        open_sample_services(&self.services, &feeds);
        let kinds = [
            ("Apple Photos", Provider::ApplePhotos, FeedScope::Partial),
            ("Google Photos", Provider::GoogleTakeout, FeedScope::Partial),
            ("OneDrive", Provider::OneDrive, FeedScope::Whole),
        ];
        for (feed, (label, provider, scope)) in feeds.iter().zip(kinds) {
            engine.catalog_mut().connect_feed(feed, label, provider, scope).map_err(refused)?;
        }
        Ok(())
    }

    /// Synthetic: the missing files arrive and OneDrive answers again.
    pub fn simulate_gaps_filled(&self) {
        fill_sample_gaps(&self.services, &sample_feeds());
    }
}
