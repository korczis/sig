//! Parity with the Elixir providers: each live provider's definition, given the response
//! bodies the Elixir tests stub (`test/sig/osint/**`, `Req.Test`), plans the same requests
//! and yields the same normalised entities (atoms as strings, dates as ISO text). The
//! network is never touched.
//!
//! Fixtures: `ares_subject.json` is the `@skoda` subject of
//! `test/sig/osint/providers/czech_republic/ares_api_test.exs`.

use serde_json::{json, Value};
use sig_osint::search::{self, Options, Plan};
use sig_osint::Registry;

fn registry() -> Registry {
    Registry::embedded()
}

fn fixture(name: &str) -> String {
    std::fs::read_to_string(format!(
        "{}/tests/fixtures/{name}",
        env!("CARGO_MANIFEST_DIR")
    ))
    .unwrap()
}

fn opts(max: Option<u64>) -> Options {
    Options {
        max_results: max,
        ..Options::default()
    }
}

fn plan(id: &str, query: &str, o: &Options) -> Plan {
    search::plan(registry().get(id).unwrap(), query, o)
}

fn request(id: &str, query: &str, o: &Options) -> search::HttpRequest {
    match plan(id, query, o) {
        Plan::Request(r) => r,
        other => panic!("{id} {query}: expected a request, got {other:?}"),
    }
}

fn parse(
    id: &str,
    query: &str,
    o: &Options,
    status: u16,
    body: &str,
) -> Result<Vec<Value>, String> {
    search::parse(registry().get(id).unwrap(), query, o, status, body)
}

fn subject() -> Value {
    serde_json::from_str(&fixture("ares_subject.json")).unwrap()
}

fn search_body(subjects: Vec<Value>) -> String {
    json!({"pocetCelkem": subjects.len(), "ekonomickeSubjekty": subjects}).to_string()
}

const ARES: &str = "https://ares.gov.cz/ekonomicke-subjekty-v-be/rest";

#[test]
fn ares_looks_an_ico_up_and_an_unknown_one_is_no_result() {
    let o = opts(None);
    let r = request("ares", " 00177041 ", &o);
    assert_eq!(r.method, "GET");
    assert_eq!(r.url, format!("{ARES}/ekonomicke-subjekty/00177041"));
    assert!(r.body.is_none());
    assert!(r
        .headers
        .contains(&("Accept".into(), "application/json".into())));

    let got = parse("ares", "00177041", &o, 200, &fixture("ares_subject.json")).unwrap();
    assert_eq!(
        got,
        vec![json!({
            "id": "00177041",
            "name": "Škoda Auto a.s.",
            "provider": "ares",
            "ico": "00177041",
            "dic": "CZ00177041",
            "address": "tř. Václava Klementa 869, Mladá Boleslav II, 29301 Mladá Boleslav",
            "legal_form": "121",
            "established": "1990-11-20",
            "dissolved": null,
            "source_url": format!("{ARES}/ekonomicke-subjekty/00177041"),
        })]
    );
    let not_found = json!({"kod": "NENALEZENO", "subKod": "VYSTUP_SUBJEKT_NENALEZEN"}).to_string();
    assert_eq!(parse("ares", "12345678", &o, 404, &not_found), Ok(vec![]));
    // other all-digit queries name no subject, without a request
    assert_eq!(
        plan("ares", "99999999999", &o),
        Plan::Done { results: vec![] }
    );
    assert_eq!(
        plan("ares", "  ", &o),
        Plan::Error {
            error: "Empty query".into()
        }
    );
}

#[test]
fn ares_searches_names_with_post() {
    let o = opts(Some(3));
    let r = request("ares", "Škoda Auto", &o);
    assert_eq!(r.method, "POST");
    assert_eq!(r.url, format!("{ARES}/ekonomicke-subjekty/vyhledat"));
    let body: Value = serde_json::from_str(r.body.as_deref().unwrap()).unwrap();
    assert_eq!(
        body,
        json!({"obchodniJmeno": "Škoda Auto", "start": 0, "pocet": 3})
    );

    let got = parse("ares", "Škoda Auto", &o, 200, &search_body(vec![subject()])).unwrap();
    assert_eq!(got.len(), 1);
    assert_eq!(got[0]["ico"], "00177041");

    // without a text address, the address is built from its parts
    let mut s = subject();
    s["sidlo"]["textovaAdresa"] = Value::Null;
    s["ico"] = Value::Null;
    s["icoId"] = json!("00177041");
    let got = parse("ares", "Škoda Auto", &o, 200, &search_body(vec![s])).unwrap();
    assert_eq!(
        got[0]["address"],
        "tř. Václava Klementa 869 Mladá Boleslav 29301"
    );
    assert_eq!(got[0]["id"], "00177041");
}

#[test]
fn ares_maps_too_many_results_and_bad_requests() {
    let o = opts(None);
    let too_many = json!({"kod": "CHYBA_VSTUPU", "subKod": "VYSTUP_PRILIS_MNOHO_VYSLEDKU"});
    assert_eq!(
        parse("ares", "České", &o, 400, &too_many.to_string()),
        Err("too_many_results".into())
    );
    assert_eq!(
        parse(
            "ares",
            "České",
            &o,
            400,
            &json!({"kod": "CHYBA_VSTUPU"}).to_string()
        ),
        Err("bad_request".into())
    );
    assert_eq!(
        parse("ares", "České", &o, 0, "connection refused"),
        Err("transport: connection refused".into())
    );
    assert_eq!(
        parse("ares", "České", &o, 200, "<html>"),
        Err("unexpected_body: not JSON".into())
    );
}
