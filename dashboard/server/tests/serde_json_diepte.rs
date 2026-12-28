//! Audit 2026-12-27, PR-01 (RUSTSEC-2026-0650): met `raw_value` (komt mee met axum) begon serde_json < 1.0.157 op de
//! magische sleutel een nieuwe parser met een verse dieptegrens, zodat de lagen optelden tot de stapel op was.

use serde_json::Value;

fn diepte(v: &Value) -> usize {
    match v {
        Value::Array(a) => 1 + a.iter().map(diepte).max().unwrap_or(0),
        Value::Object(o) => 1 + o.values().map(diepte).max().unwrap_or(0),
        _ => 0,
    }
}

#[test]
fn geneste_rawvalue_blijft_binnen_de_dieptegrens() {
    // Elke laag blijft onder de grens van 128, samen ver erboven.
    let mut waarde = String::from("0");
    for _ in 0..10 {
        let tekst = format!("{}{waarde}{}", "[".repeat(120), "]".repeat(120));
        let tekst = serde_json::to_string(&tekst).unwrap();
        waarde = format!("{{\"$serde_json::private::RawValue\":{tekst}}}");
    }
    // Ruime stapel: ook met een lekke versie faalt de test netjes i.p.v. het testproces te doden.
    std::thread::Builder::new()
        .stack_size(64 << 20)
        .spawn(move || {
            if let Ok(v) = serde_json::from_str::<Value>(&waarde) {
                assert!(diepte(&v) <= 128, "diepte {} voorbij de grens", diepte(&v));
            }
        })
        .unwrap()
        .join()
        .unwrap();
}
