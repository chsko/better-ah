//! Item details from Blizzard's item endpoint (#413, spec #412): what the collector needs to
//! tell a disenchantable green and its Disenchant target item type, as Better AH's
//! `Targets.typeOf` (BetterAH/Core/Targets.lua) does in game.

use serde::{Deserialize, Serialize};
use serde_json::Value;

/// One item's details. Stored as a JSON array to keep the stats file small: adding a field
/// changes its length, so old state files then need a fallback or a stats VERSION bump.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(from = "(u16, u8, u8, u8, String)", into = "(u16, u8, u8, u8, String)")]
pub struct ItemInfo {
    /// Item level.
    pub level: u16,
    /// 0 poor, 1 common, 2 uncommon (green), 3 rare, 4 epic, 5 legendary, 6 artifact, 7 heirloom.
    pub quality: u8,
    /// Item class ID: 2 weapon, 4 armor.
    pub class: u8,
    /// Item subclass ID (Enum.ItemArmorSubclass / Enum.ItemWeaponSubclass).
    pub subclass: u8,
    /// The inventory type as the API spells it, like `FINGER` or `WEAPON`.
    pub slot: String,
}

impl From<(u16, u8, u8, u8, String)> for ItemInfo {
    fn from((level, quality, class, subclass, slot): (u16, u8, u8, u8, String)) -> Self {
        ItemInfo {
            level,
            quality,
            class,
            subclass,
            slot,
        }
    }
}

impl From<ItemInfo> for (u16, u8, u8, u8, String) {
    fn from(i: ItemInfo) -> Self {
        (i.level, i.quality, i.class, i.subclass, i.slot)
    }
}

/// Quality 2: what Disenchant targets buy.
pub const UNCOMMON: u8 = 2;

fn quality_of(kind: &str) -> Option<u8> {
    Some(match kind {
        "POOR" => 0,
        "COMMON" => 1,
        "UNCOMMON" => 2,
        "RARE" => 3,
        "EPIC" => 4,
        "LEGENDARY" => 5,
        "ARTIFACT" => 6,
        "HEIRLOOM" => 7,
        _ => return None,
    })
}

/// The details in an item endpoint answer, `None` when a field is missing or odd.
pub fn from_api(v: &Value) -> Option<ItemInfo> {
    let num = |v: Option<&Value>| v.and_then(Value::as_u64);
    let level = u16::try_from(num(v.get("level"))?).ok()?;
    let quality = quality_of(v.get("quality")?.get("type")?.as_str()?)?;
    let class = u8::try_from(num(v.get("item_class").and_then(|c| c.get("id")))?).ok()?;
    let subclass = u8::try_from(num(v.get("item_subclass").and_then(|c| c.get("id")))?).ok()?;
    let slot = v
        .get("inventory_type")
        .and_then(|t| t.get("type"))
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    Some(ItemInfo {
        level,
        quality,
        class,
        subclass,
        slot,
    })
}

/// Disenchant target item types, in `Targets.TYPES` order.
pub const TYPES: [&str; 9] = [
    "cloth", "leather", "mail", "plate", "shield", "jewelry", "onehand", "twohand", "ranged",
];

/// The item's Disenchant target type (one of `TYPES`), or `None`: the same rules as
/// `Targets.typeOf`. Misc armor counts as jewelry only in ring, neck and trinket slots.
pub fn target_type(i: &ItemInfo) -> Option<&'static str> {
    match i.class {
        4 => match i.subclass {
            0 if matches!(i.slot.as_str(), "FINGER" | "NECK" | "TRINKET") => Some("jewelry"),
            1 => Some("cloth"),
            2 => Some("leather"),
            3 => Some("mail"),
            4 => Some("plate"),
            6 => Some("shield"),
            _ => None,
        },
        2 => match i.subclass {
            0 | 4 | 7 | 13 | 15 => Some("onehand"),
            1 | 5 | 6 | 8 | 10 => Some("twohand"),
            2 | 3 | 16 | 18 | 19 => Some("ranged"),
            _ => None,
        },
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn info(class: u8, subclass: u8, slot: &str) -> ItemInfo {
        ItemInfo {
            level: 28,
            quality: UNCOMMON,
            class,
            subclass,
            slot: slot.into(),
        }
    }

    #[test]
    fn reads_the_item_endpoint() {
        let v = json!({ "id": 7413, "name": "Ridgeback Bracers", "level": 28, "required_level": 23,
            "quality": { "type": "UNCOMMON", "name": "Uncommon" },
            "item_class": { "id": 4, "name": "Armor" }, "item_subclass": { "id": 2, "name": "Leather" },
            "inventory_type": { "type": "WRIST", "name": "Wrist" } });
        assert_eq!(from_api(&v), Some(info(4, 2, "WRIST")));
        assert_eq!(from_api(&json!({ "name": "x" })), None);
        assert_eq!(
            from_api(&json!({ "level": 1, "quality": { "type": "WEIRD" },
                "item_class": { "id": 4 }, "item_subclass": { "id": 1 } })),
            None
        );
    }

    #[test]
    fn tells_target_types_like_the_addon() {
        assert_eq!(target_type(&info(4, 1, "CLOAK")), Some("cloth"));
        assert_eq!(target_type(&info(4, 4, "CHEST")), Some("plate"));
        assert_eq!(target_type(&info(4, 6, "SHIELD")), Some("shield"));
        assert_eq!(target_type(&info(4, 0, "FINGER")), Some("jewelry"));
        assert_eq!(
            target_type(&info(4, 0, "TABARD")),
            None,
            "misc, not jewelry"
        );
        assert_eq!(target_type(&info(2, 15, "WEAPON")), Some("onehand"));
        assert_eq!(target_type(&info(2, 10, "TWOHWEAPON")), Some("twohand"));
        assert_eq!(target_type(&info(2, 19, "RANGEDRIGHT")), Some("ranged"));
        assert_eq!(
            target_type(&info(2, 20, "TWOHWEAPON")),
            None,
            "fishing poles"
        );
        assert_eq!(target_type(&info(7, 1, "")), None);
    }

    #[test]
    fn stores_as_a_short_array() {
        let s = serde_json::to_string(&info(4, 2, "WRIST")).unwrap();
        assert_eq!(s, r#"[28,2,4,2,"WRIST"]"#);
        let back: ItemInfo = serde_json::from_str(&s).unwrap();
        assert_eq!(back, info(4, 2, "WRIST"));
    }
}
