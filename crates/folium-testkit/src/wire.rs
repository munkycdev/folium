//! Client side of the guard protocol (`guard/PROTOCOL.md`).
//!
//! The candidate process holds no media and no storage. It can only ask the
//! trusted host, one JSON line at a time, and the host records every request
//! before answering it. The trace therefore never depends on the candidate
//! reporting its own behaviour.

use serde_json::{Value, json};
use std::io::{self, BufRead, Write};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

/// A request the host refused, with the host's error code.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Refused(pub String);

struct Pipes {
    input: Box<dyn BufRead + Send>,
    output: Box<dyn Write + Send>,
}

/// A connection to the trusted host. Clones share one connection.
#[derive(Clone)]
pub struct Wire(Arc<Mutex<Pipes>>);

impl Wire {
    /// Connects over this process's standard input and output.
    pub fn stdio() -> Self {
        Self::new(io::BufReader::new(io::stdin()), io::stdout())
    }

    /// Connects over arbitrary streams.
    pub fn new(input: impl BufRead + Send + 'static, output: impl Write + Send + 'static) -> Self {
        Self(Arc::new(Mutex::new(Pipes { input: Box::new(input), output: Box::new(output) })))
    }

    fn pipes(&self) -> MutexGuard<'_, Pipes> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn send(&self, message: &Value) -> io::Result<()> {
        let mut pipes = self.pipes();
        writeln!(pipes.output, "{message}")?;
        pipes.output.flush()
    }

    fn receive(&self) -> io::Result<Option<Value>> {
        let mut line = String::new();
        if self.pipes().input.read_line(&mut line)? == 0 {
            return Ok(None);
        }
        serde_json::from_str(&line).map(Some).map_err(io::Error::from)
    }

    /// Waits for the host's next command. `None` means the host hung up.
    pub fn next_command(&self) -> io::Result<Option<Value>> {
        self.receive()
    }

    /// Finishes the current command.
    pub fn done(&self, result: Value) -> io::Result<()> {
        self.send(&json!({ "done": result }))
    }

    /// Performs one storage request. A broken connection is reported as the
    /// `disconnected` refusal, because the caller must treat it as "unknown".
    pub fn request(&self, op: &str, mut fields: Value) -> Result<Value, Refused> {
        fields["op"] = op.into();
        let reply = self.send(&fields).and_then(|()| self.receive());
        match reply {
            Ok(Some(mut reply)) => match reply["err"].as_str() {
                Some(code) => Err(Refused(code.to_owned())),
                None => Ok(reply["ok"].take()),
            },
            _ => Err(Refused("disconnected".to_owned())),
        }
    }
}

/// Lowercase hexadecimal, the protocol's encoding for file bytes.
pub fn to_hex(bytes: &[u8]) -> String {
    use std::fmt::Write as _;
    bytes.iter().fold(String::with_capacity(bytes.len() * 2), |mut out, b| {
        let _ = write!(out, "{b:02x}");
        out
    })
}

/// Reverses [`to_hex`]. `None` if the text is not hexadecimal.
pub fn from_hex(text: &str) -> Option<Vec<u8>> {
    let digits: Option<Vec<u8>> =
        text.chars().map(|c| c.to_digit(16).and_then(|d| u8::try_from(d).ok())).collect();
    let digits = digits?;
    digits
        .len()
        .is_multiple_of(2)
        .then(|| digits.as_chunks::<2>().0.iter().map(|p| p[0] << 4 | p[1]).collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hex_round_trips() {
        let bytes: Vec<u8> = (0..=255).collect();
        assert_eq!(from_hex(&to_hex(&bytes)), Some(bytes));
        assert_eq!(from_hex("0"), None);
        assert_eq!(from_hex("zz"), None);
    }

    #[test]
    fn a_lost_host_is_not_a_success() {
        let wire = Wire::new(io::empty(), io::sink());
        assert_eq!(wire.request("source-list", json!({})), Err(Refused("disconnected".into())));
    }
}
