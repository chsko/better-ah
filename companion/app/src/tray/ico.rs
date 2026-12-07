//! Picks one image out of a Windows .ico file (#383), so the tray icon can load the size the
//! taskbar wants. Pure and bounds-checked: a bad file gives None, never a panic.

/// The image closest to `size` px: the smallest one at least that big, else the largest.
pub fn pick(ico: &[u8], size: u32) -> Option<&[u8]> {
    let count = u16::from_le_bytes([*ico.get(4)?, *ico.get(5)?]) as usize;
    let mut best: Option<(u32, &[u8])> = None;
    for i in 0..count {
        let e = ico.get(6 + 16 * i..6 + 16 * (i + 1))?;
        let w = if e[0] == 0 { 256 } else { e[0] as u32 };
        let len = u32::from_le_bytes([e[8], e[9], e[10], e[11]]) as usize;
        let off = u32::from_le_bytes([e[12], e[13], e[14], e[15]]) as usize;
        let Some(bits) = ico.get(off..off.checked_add(len)?) else {
            continue;
        };
        let better = match best {
            None => true,
            Some((bw, _)) => (w >= size && (bw < size || w < bw)) || (bw < size && w > bw),
        };
        if better {
            best = Some((w, bits));
        }
    }
    best.map(|(_, bits)| bits)
}

#[cfg(test)]
mod tests {
    use super::*;

    const ICONS: [&[u8]; 3] = [
        include_bytes!("../../../../assets/logo/better-ah.ico"),
        include_bytes!("../../../../assets/logo/better-ah-error.ico"),
        include_bytes!("../../../../assets/logo/better-ah-update.ico"),
    ];

    /// Width of a PNG image, or of a DIB (BITMAPINFOHEADER) one.
    fn width(bits: &[u8]) -> u32 {
        if bits.starts_with(b"\x89PNG") {
            u32::from_be_bytes([bits[16], bits[17], bits[18], bits[19]])
        } else {
            u32::from_le_bytes([bits[4], bits[5], bits[6], bits[7]])
        }
    }

    #[test]
    fn the_logo_icons_have_every_tray_size() {
        for ico in ICONS {
            for (want, got) in [(16, 16), (20, 20), (24, 24), (32, 32), (40, 48), (300, 256)] {
                assert_eq!(width(pick(ico, want).unwrap()), got, "asked for {want}");
            }
        }
    }

    #[test]
    fn bad_files_give_none() {
        assert_eq!(pick(b"", 16), None);
        assert_eq!(pick(&[0, 0, 1, 0, 5, 0], 16), None);
        // One entry pointing past the end of the file.
        let mut ico = vec![0, 0, 1, 0, 1, 0, 16, 16, 0, 0, 1, 0, 32, 0];
        ico.extend(100u32.to_le_bytes());
        ico.extend(22u32.to_le_bytes());
        assert_eq!(pick(&ico, 16), None);
    }
}
