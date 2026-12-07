//! Reads the SavedVariables file WoW writes for an addon (#392): `Name = value` lines whose
//! values are Lua literals (nil, booleans, numbers, strings and tables). Pure and strict: a file
//! cut off mid-write is an error, never part of the data.

use std::collections::BTreeMap;

/// A Lua value. A table keeps its list part (keys 1..n) apart from its other keys; number keys
/// outside the list part are kept as text (`"7"`), the way WoW writes `[7] = ...`.
#[derive(Clone, Debug, PartialEq)]
pub enum Lua {
    Nil,
    Bool(bool),
    Num(f64),
    Str(String),
    Table(Table),
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Table {
    pub list: Vec<Lua>,
    pub map: BTreeMap<String, Lua>,
}

impl Lua {
    pub fn get(&self, key: &str) -> Option<&Lua> {
        match self {
            Lua::Table(t) => t.map.get(key),
            _ => None,
        }
    }

    /// The list part, or nothing for a value that isn't a table.
    pub fn list(&self) -> &[Lua] {
        match self {
            Lua::Table(t) => &t.list,
            _ => &[],
        }
    }

    pub fn map(&self) -> Option<&BTreeMap<String, Lua>> {
        match self {
            Lua::Table(t) => Some(&t.map),
            _ => None,
        }
    }

    pub fn num(&self) -> Option<f64> {
        match self {
            Lua::Num(n) if n.is_finite() => Some(*n),
            _ => None,
        }
    }

    /// A whole number (rounded), as the addon keeps copper, times and counts.
    pub fn int(&self) -> Option<i64> {
        self.num().map(|n| n.round() as i64)
    }

    pub fn str(&self) -> Option<&str> {
        match self {
            Lua::Str(s) => Some(s),
            _ => None,
        }
    }
}

/// Every global in the file, by name.
pub fn parse(text: &str) -> Result<BTreeMap<String, Lua>, String> {
    let mut p = Parser {
        s: text.as_bytes(),
        i: 0,
    };
    let mut out = BTreeMap::new();
    loop {
        p.skip();
        if p.i >= p.s.len() {
            return Ok(out);
        }
        let name = p.name()?;
        p.skip();
        p.expect(b'=')?;
        let v = p.value()?;
        out.insert(name, v);
    }
}

struct Parser<'a> {
    s: &'a [u8],
    i: usize,
}

impl Parser<'_> {
    fn err<T>(&self, what: &str) -> Result<T, String> {
        let line = self.s[..self.i.min(self.s.len())]
            .iter()
            .filter(|&&b| b == b'\n')
            .count()
            + 1;
        Err(format!("line {line}: {what}"))
    }

    fn peek(&self) -> Option<u8> {
        self.s.get(self.i).copied()
    }

    /// Skips white space and `--` comments (WoW writes `-- [1]` after list entries).
    fn skip(&mut self) {
        loop {
            while self.peek().is_some_and(|b| b.is_ascii_whitespace()) {
                self.i += 1;
            }
            if self.s[self.i.min(self.s.len())..].starts_with(b"--") {
                while self.peek().is_some_and(|b| b != b'\n') {
                    self.i += 1;
                }
            } else {
                return;
            }
        }
    }

    fn expect(&mut self, b: u8) -> Result<(), String> {
        if self.peek() == Some(b) {
            self.i += 1;
            Ok(())
        } else {
            self.err(&format!("expected '{}'", b as char))
        }
    }

    fn name(&mut self) -> Result<String, String> {
        let start = self.i;
        while self
            .peek()
            .is_some_and(|b| b.is_ascii_alphanumeric() || b == b'_')
        {
            self.i += 1;
        }
        if start == self.i || self.s[start].is_ascii_digit() {
            return self.err("expected a name");
        }
        Ok(String::from_utf8_lossy(&self.s[start..self.i]).into_owned())
    }

    fn value(&mut self) -> Result<Lua, String> {
        self.skip();
        match self.peek() {
            None => self.err("the file ends early"),
            Some(b'{') => self.table(),
            Some(b'"') | Some(b'\'') => Ok(Lua::Str(self.string()?)),
            Some(b) if b == b'-' || b == b'.' || b.is_ascii_digit() => self.number(),
            Some(_) => match self.name()?.as_str() {
                "nil" => Ok(Lua::Nil),
                "true" => Ok(Lua::Bool(true)),
                "false" => Ok(Lua::Bool(false)),
                "inf" => Ok(Lua::Num(f64::INFINITY)),
                "nan" => {
                    self.nan_tail();
                    Ok(Lua::Num(f64::NAN))
                }
                _ => self.err("unexpected word"),
            },
        }
    }

    fn number(&mut self) -> Result<Lua, String> {
        let start = self.i;
        while self
            .peek()
            .is_some_and(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'-' || b == b'+')
        {
            self.i += 1;
        }
        let text = std::str::from_utf8(&self.s[start..self.i]).unwrap_or("");
        if text.ends_with("nan") {
            // The Windows C runtime writes NaN as "-nan(ind)".
            self.nan_tail();
            return Ok(Lua::Num(f64::NAN));
        }
        let n = if let Some(hex) = text.strip_prefix("0x") {
            i64::from_str_radix(hex, 16).ok().map(|v| v as f64)
        } else if let Some(hex) = text.strip_prefix("-0x") {
            i64::from_str_radix(hex, 16).ok().map(|v| -(v as f64))
        } else {
            match text {
                "-inf" => Some(f64::NEG_INFINITY),
                "-nan" => Some(f64::NAN),
                _ => text.parse::<f64>().ok(),
            }
        };
        match n {
            Some(n) => Ok(Lua::Num(n)),
            None => self.err("bad number"),
        }
    }

    /// Skips the "(ind)" of "nan(ind)".
    fn nan_tail(&mut self) {
        if self.peek() == Some(b'(') {
            while self.peek().is_some_and(|b| b != b')') {
                self.i += 1;
            }
            self.i += 1;
        }
    }

    fn string(&mut self) -> Result<String, String> {
        let quote = self.s[self.i];
        self.i += 1;
        let mut out = Vec::new();
        loop {
            let Some(b) = self.peek() else {
                return self.err("the file ends inside a string");
            };
            self.i += 1;
            match b {
                b'\\' => {
                    let Some(e) = self.peek() else {
                        return self.err("the file ends inside a string");
                    };
                    self.i += 1;
                    match e {
                        b'n' => out.push(b'\n'),
                        b't' => out.push(b'\t'),
                        b'r' => out.push(b'\r'),
                        b'a' => out.push(7),
                        b'b' => out.push(8),
                        b'f' => out.push(12),
                        b'v' => out.push(11),
                        b'\n' => out.push(b'\n'),
                        b'0'..=b'9' => {
                            let mut v = u32::from(e - b'0');
                            for _ in 0..2 {
                                match self.peek() {
                                    Some(d) if d.is_ascii_digit() => {
                                        v = v * 10 + u32::from(d - b'0');
                                        self.i += 1;
                                    }
                                    _ => break,
                                }
                            }
                            if v > 255 {
                                return self.err("bad escape");
                            }
                            out.push(v as u8);
                        }
                        other => out.push(other),
                    }
                }
                b'\n' => return self.err("line break inside a string"),
                _ if b == quote => break,
                _ => out.push(b),
            }
        }
        Ok(String::from_utf8_lossy(&out).into_owned())
    }

    fn table(&mut self) -> Result<Lua, String> {
        self.i += 1;
        let mut t = Table::default();
        // Entries written without a key, then `[n] = v` for n = len + 1 continue the list.
        let mut keyed: BTreeMap<String, Lua> = BTreeMap::new();
        loop {
            self.skip();
            match self.peek() {
                None => return self.err("the file ends inside a table"),
                Some(b'}') => {
                    self.i += 1;
                    break;
                }
                Some(b'[') => {
                    self.i += 1;
                    let k = self.value()?;
                    self.skip();
                    self.expect(b']')?;
                    self.skip();
                    self.expect(b'=')?;
                    let v = self.value()?;
                    let key = match k {
                        Lua::Str(s) => s,
                        Lua::Num(n) if n.is_finite() && n.fract() == 0.0 => {
                            format!("{}", n as i64)
                        }
                        Lua::Num(n) => format!("{n}"),
                        Lua::Bool(b) => b.to_string(),
                        _ => return self.err("bad table key"),
                    };
                    keyed.insert(key, v);
                }
                Some(b) if (b.is_ascii_alphabetic() || b == b'_') && self.is_name_key() => {
                    let k = self.name()?;
                    self.skip();
                    self.expect(b'=')?;
                    let v = self.value()?;
                    keyed.insert(k, v);
                }
                Some(_) => {
                    let v = self.value()?;
                    t.list.push(v);
                }
            }
            self.skip();
            match self.peek() {
                Some(b',') | Some(b';') => self.i += 1,
                Some(b'}') => {}
                None => return self.err("the file ends inside a table"),
                Some(_) => return self.err("expected ',' or '}'"),
            }
        }
        // Move `[len+1]`, `[len+2]`, ... into the list part; nil entries end it.
        loop {
            let next = (t.list.len() + 1).to_string();
            match keyed.remove(&next) {
                Some(Lua::Nil) | None => break,
                Some(v) => t.list.push(v),
            }
        }
        while t.list.last() == Some(&Lua::Nil) {
            t.list.pop();
        }
        keyed.retain(|_, v| *v != Lua::Nil);
        t.map = keyed;
        Ok(Lua::Table(t))
    }

    /// Whether a word here is `name =` (a key), not a value like `true`.
    fn is_name_key(&self) -> bool {
        let mut j = self.i;
        while self
            .s
            .get(j)
            .is_some_and(|b| b.is_ascii_alphanumeric() || *b == b'_')
        {
            j += 1;
        }
        while self.s.get(j).is_some_and(|b| b.is_ascii_whitespace()) {
            j += 1;
        }
        self.s.get(j) == Some(&b'=') && self.s.get(j + 1) != Some(&b'=')
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = r#"
BetterAHDB = {
	["ledger"] = {
		["entries"] = {
			{
				["c"] = 12500,
				["k"] = "sale",
				["name"] = "Large Glimmering Shard",
				["t"] = 1795694400,
				["n"] = 5,
				["cut"] = 625,
				["char"] = "Thrall-Normal",
			}, -- [1]
			{
				["c"] = 300,
				["k"] = "deposit",
				["t"] = 1795694500.5,
			}, -- [2]
		},
		["v"] = 2,
	},
	["names"] = {
		[2452] = "Swiftthistle",
		[7] = "Odd \"quoted\" \\ name\nsecond line",
	},
	["flag"] = true,
	["off"] = false,
	["gone"] = nil,
}
BetterAHCharDB = nil
"#;

    #[test]
    fn reads_a_saved_variables_file() {
        let g = parse(SAMPLE).unwrap();
        let db = &g["BetterAHDB"];
        let entries = db.get("ledger").unwrap().get("entries").unwrap().list();
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].get("k").unwrap().str(), Some("sale"));
        assert_eq!(entries[0].get("c").unwrap().int(), Some(12500));
        assert_eq!(entries[1].get("t").unwrap().num(), Some(1795694500.5));
        assert_eq!(db.get("ledger").unwrap().get("v").unwrap().int(), Some(2));
        let names = db.get("names").unwrap();
        assert_eq!(names.get("2452").unwrap().str(), Some("Swiftthistle"));
        assert_eq!(
            names.get("7").unwrap().str(),
            Some("Odd \"quoted\" \\ name\nsecond line")
        );
        assert_eq!(db.get("flag"), Some(&Lua::Bool(true)));
        assert_eq!(db.get("off"), Some(&Lua::Bool(false)));
        assert_eq!(db.get("gone"), None);
        assert_eq!(g["BetterAHCharDB"], Lua::Nil);
    }

    #[test]
    fn keyed_list_entries_join_the_list() {
        let g = parse("X = { [1] = \"a\", [2] = \"b\", [4] = \"d\" }").unwrap();
        let x = &g["X"];
        assert_eq!(x.list().len(), 2);
        assert_eq!(x.get("4").unwrap().str(), Some("d"));
    }

    #[test]
    fn plain_name_keys_and_decimal_escapes() {
        let g = parse("X = { a = 1, b = \"\\65\\066\", c = -2.5e3, d = 0x10 }").unwrap();
        let x = &g["X"];
        assert_eq!(x.get("a").unwrap().int(), Some(1));
        assert_eq!(x.get("b").unwrap().str(), Some("AB"));
        assert_eq!(x.get("c").unwrap().num(), Some(-2500.0));
        assert_eq!(x.get("d").unwrap().int(), Some(16));
    }

    #[test]
    fn utf8_text_survives() {
        let g = parse("X = { \"Mender’s Shoulders\" }").unwrap();
        assert_eq!(g["X"].list()[0].str(), Some("Mender’s Shoulders"));
    }

    #[test]
    fn a_cut_off_file_is_an_error() {
        for cut in [20, 120, 250, SAMPLE.len() - 30] {
            assert!(parse(&SAMPLE[..cut]).is_err(), "cut at {cut}");
        }
    }

    #[test]
    fn junk_is_an_error() {
        assert!(parse("X = { ] }").is_err());
        assert!(parse("= 5").is_err());
        assert!(parse("X = { 1 2 }").is_err());
    }

    #[test]
    fn odd_numbers_do_not_break_the_file() {
        let g = parse("X = { a = -nan(ind), b = nan, c = 1.5e+20, [0.5] = 1, d = inf }").unwrap();
        let x = &g["X"];
        assert!(x.get("a").unwrap().num().is_none());
        assert!(x.get("b").unwrap().num().is_none());
        assert_eq!(x.get("c").unwrap().num(), Some(1.5e20));
        assert_eq!(x.get("0.5").unwrap().int(), Some(1));
        assert!(x.get("d").unwrap().num().is_none());
    }

    #[test]
    fn empty_file_has_no_globals() {
        assert!(parse("").unwrap().is_empty());
        assert!(parse("-- nothing\n").unwrap().is_empty());
    }
}
