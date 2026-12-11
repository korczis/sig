//! Parity with the Elixir providers: each live provider's definition, given the response
//! bodies the Elixir tests stub (`test/sig/osint/**`, `Req.Test`), plans the same requests
//! and yields the same normalised entities (atoms as strings, dates as ISO text). The
//! network is never touched.
//!
//! Fixtures: `ares_subject.json` is the `@skoda` subject of
//! `test/sig/osint/providers/czech_republic/ares_api_test.exs`; the public register body is
//! that file's `register`. The Elixir tests stub no Justice.cz or ČÚZK body, so
//! `justice_ico.html`, `justice_name.html` (the results section of two real search pages) and
//! `cuzk_capabilities.xml` (the real WMS capabilities, contact block removed) were recorded
//! once, and the expected values were read off them independently.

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
    plan_op(id, "search", query, o)
}

fn plan_op(id: &str, op: &str, query: &str, o: &Options) -> Plan {
    search::plan(registry().get(id).unwrap(), op, query, o)
}

fn request_op(id: &str, op: &str, query: &str, o: &Options) -> search::HttpRequest {
    match plan_op(id, op, query, o) {
        Plan::Request(r) => r,
        other => panic!("{id} {op} {query}: expected a request, got {other:?}"),
    }
}

fn parse_op(
    id: &str,
    op: &str,
    query: &str,
    o: &Options,
    status: u16,
    body: &str,
) -> Result<Vec<Value>, String> {
    search::parse(registry().get(id).unwrap(), op, query, o, status, body)
}

fn entity(id: &str, query: &str, o: &Options, status: u16, body: &str) -> Result<Value, String> {
    parse_op(id, "entity", query, o, status, body).and_then(search::single)
}

fn error(e: &str) -> Plan {
    Plan::Error { error: e.into() }
}

fn none() -> Plan {
    Plan::Done { results: vec![] }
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
    parse_op(id, "search", query, o, status, body)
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

#[test]
fn ares_get_entity() {
    let o = opts(None);
    let r = request_op("ares", "entity", "00177041", &o);
    assert_eq!(r.url, format!("{ARES}/ekonomicke-subjekty/00177041"));
    let e = entity("ares", "00177041", &o, 200, &fixture("ares_subject.json")).unwrap();
    assert_eq!(e["provider"], "ares");
    assert_eq!(
        entity("ares", "12345678", &o, 404, "{}"),
        Err("not_found".into())
    );
    assert_eq!(
        plan_op("ares", "entity", "x", &o),
        error("Invalid IČO: \"x\"")
    );
    assert_eq!(plan_op("ares", "relationships", "00177041", &o), none());
    assert_eq!(plan_op("ares", "documents", "00177041", &o), none());
}

#[test]
fn ares_business_maps_the_subject_and_its_tax_registration() {
    let o = opts(None);
    let e = entity(
        "ares_business",
        "00177041",
        &o,
        200,
        &fixture("ares_subject.json"),
    )
    .unwrap();
    assert_eq!(
        e,
        json!({
            "id": "00177041",
            "name": "Škoda Auto a.s.",
            "type": "company",
            "legal_form": "121",
            "ico": "00177041",
            "dic": "CZ00177041",
            "address": {
                "street": "tř. Václava Klementa 869",
                "city": "Mladá Boleslav",
                "postal_code": "29301",
                "country": "CZ",
                "text": "tř. Václava Klementa 869, Mladá Boleslav II, 29301 Mladá Boleslav",
            },
            "status": "active",
            "founded": "1990-11-20",
            "confidence": 0.98,
            "source": "ARES",
            "last_updated": "2026-06-05T00:00:00Z",
            "source_url": format!("{ARES}/ekonomicke-subjekty/00177041"),
            "financial": {"vat_number": "CZ00177041", "tax_office": "048", "vat_payer": true},
        })
    );
    // the search entity has no financial part; a sole trader's legal form is 10x
    let mut trader = subject();
    trader["pravniForma"] = json!("101");
    trader["datumZaniku"] = json!("2020-01-01");
    let found = parse(
        "ares_business",
        "Jan Novák",
        &o,
        200,
        &search_body(vec![trader]),
    )
    .unwrap();
    assert_eq!(found[0]["type"], "entrepreneur");
    assert_eq!(found[0]["status"], "dissolved");
    assert!(found[0].get("financial").is_none());
    let body: Value = serde_json::from_str(
        request("ares_business", "Škoda Auto", &opts(Some(5000)))
            .body
            .as_deref()
            .unwrap(),
    )
    .unwrap();
    assert_eq!(body["pocet"], 1000);
    assert!(request("ares_business", "Škoda", &o)
        .body
        .unwrap()
        .contains("\"pocet\":100"));
    assert_eq!(
        plan("ares_business", "123", &o),
        error("Invalid IČO format: \"123\"")
    );
    assert_eq!(plan("ares_business", "ab", &o), error("Query too short"));
    assert_eq!(
        parse("ares_business", "00177041", &o, 404, "{}"),
        Ok(vec![])
    );
}

#[test]
fn ares_business_reads_managers_and_owners_from_the_public_register() {
    let register = json!({
        "zaznamy": [{
            "primarniZaznam": true,
            "statutarniOrgany": [{"clenoveOrganu": [
                {"nazevAngazma": "Člen statutárního orgánu", "datumZapisu": "2020-01-01",
                 "fyzickaOsoba": {"jmeno": "Jan", "prijmeni": "Novák"}},
                {"datumVymazu": "2019-01-01",
                 "fyzickaOsoba": {"jmeno": "Old", "prijmeni": "Member"}}
            ]}],
            "akcionari": [{"clenoveOrganu": [
                {"nazevAngazma": "Akcionář",
                 "pravnickaOsoba": {"ico": "00000001", "obchodniJmeno": "Parent a.s."}}
            ]}]
        }]
    })
    .to_string();
    let o = opts(None);
    let r = request_op("ares_business", "relationships", "00177041", &o);
    assert_eq!(r.url, format!("{ARES}/ekonomicke-subjekty-vr/00177041"));
    let rel = parse_op(
        "ares_business",
        "relationships",
        "00177041",
        &o,
        200,
        &register,
    )
    .unwrap();
    assert_eq!(
        rel,
        vec![
            json!({"id": "rel_00177041_manager_Jan Novák", "from_entity": "00177041",
                   "to_entity": "Jan Novák", "to_name": "Jan Novák",
                   "relationship_type": "manager", "role": "Člen statutárního orgánu",
                   "strength": 1.0, "confidence": 0.95, "source": "ARES",
                   "established_date": "2020-01-01"}),
            json!({"id": "rel_00177041_owner_00000001", "from_entity": "00177041",
                   "to_entity": "00000001", "to_name": "Parent a.s.",
                   "relationship_type": "owner", "role": "Akcionář",
                   "strength": 1.0, "confidence": 0.95, "source": "ARES",
                   "established_date": null}),
        ]
    );
    assert_eq!(
        parse_op("ares_business", "relationships", "00177041", &o, 404, "{}"),
        Ok(vec![])
    );
    let docs = plan_op("ares_business", "documents", "00177041", &o);
    let Plan::Done { results } = docs else {
        panic!("{docs:?}")
    };
    assert_eq!(
        results[0]["url"],
        "https://or.justice.cz/ias/ui/rejstrik-$firma?ico=00177041"
    );
    assert_eq!(results[0]["id"], "ares_doc_ref_00177041");
    assert_eq!(plan_op("ares_business", "documents", "x", &o), none());
}

#[test]
fn dph_returns_vat_payers_only_keyed_by_vat_number() {
    let o = opts(None);
    let r = request("dph", "cz00177041", &o);
    assert_eq!(r.url, format!("{ARES}/ekonomicke-subjekty/00177041"));
    let found = parse("dph", "CZ00177041", &o, 200, &fixture("ares_subject.json")).unwrap();
    assert_eq!(
        found,
        vec![json!({
            "id": "CZ00177041", "vat_number": "CZ00177041", "ico": "00177041",
            "name": "Škoda Auto a.s.",
            "address": "tř. Václava Klementa 869, Mladá Boleslav II, 29301 Mladá Boleslav",
            "tax_office": "048", "vat_group_number": null, "status": "registered",
            "source": "dph", "source_url": format!("{ARES}/ekonomicke-subjekty/00177041"),
        })]
    );
    let e = entity("dph", "CZ00177041", &o, 200, &fixture("ares_subject.json")).unwrap();
    assert_eq!(e["id"], "CZ00177041");
    let mut not_a_payer = subject();
    not_a_payer["seznamRegistraci"]["stavZdrojeDph"] = json!("NEEXISTUJICI");
    not_a_payer["ico"] = json!("00000002");
    let body = search_body(vec![subject(), not_a_payer]);
    let names = parse("dph", "Škoda Auto", &o, 200, &body).unwrap();
    assert_eq!(names.len(), 1);
    assert_eq!(names[0]["ico"], "00177041");
    assert_eq!(plan("dph", "CZ7103192745", &o), none());
    assert_eq!(
        entity("dph", "00177041", &o, 404, "{}"),
        Err("not_found".into())
    );
    assert_eq!(
        plan_op("dph", "entity", "Škoda", &o),
        error("Invalid VAT number or IČO: \"Škoda\"")
    );
}

#[test]
fn res_and_rzp_read_their_ares_sources() {
    let o = opts(None);
    assert_eq!(
        request("res", "00177041", &o).url,
        format!("{ARES}/ekonomicke-subjekty-res/00177041")
    );
    let mut primary = subject();
    primary["primarniZaznam"] = json!(true);
    primary["czNace"] = json!(["29100"]);
    let mut other = subject();
    other["obchodniJmeno"] = json!("Older name");
    let body = json!({"zaznamy": [other, primary]}).to_string();
    let found = parse("res", "00177041", &o, 200, &body).unwrap();
    assert_eq!(found[0]["name"], "Škoda Auto a.s.");
    assert_eq!(found[0]["source"], "res");
    assert_eq!(found[0]["nace"], json!(["29100"]));
    assert_eq!(
        found[0]["source_url"],
        format!("{ARES}/ekonomicke-subjekty-res/00177041")
    );
    assert_eq!(found[1]["name"], "Older name");
    assert_eq!(parse("res", "00177041", &o, 200, "{}"), Ok(vec![]));
    let mut inactive = subject();
    inactive["seznamRegistraci"]["stavZdrojeRes"] = json!("NEEXISTUJICI");
    let names = parse(
        "res",
        "Škoda",
        &o,
        200,
        &search_body(vec![subject(), inactive]),
    )
    .unwrap();
    assert_eq!(names.len(), 1);
    assert_eq!(
        entity("res", "00177041", &o, 404, "{}"),
        Err("not_found".into())
    );

    let rzp =
        json!({"zaznamy": [{"ico": "00177041", "obchodniJmeno": "Škoda Auto a.s."}]}).to_string();
    let e = entity("rzp", "00177041", &o, 200, &rzp).unwrap();
    assert_eq!(e["trade_licenses"], json!([]));
    assert_eq!(e["ico"], "00177041");
    let licensed = json!({"zaznamy": [{"ico": "1", "primarniZaznam": true, "zivnosti": [
        {"predmetPodnikani": "Hostinská činnost", "druhZivnosti": "R", "datumVzniku": "2000-01-01"}]}]})
    .to_string();
    let found = parse("rzp", "00000001", &o, 200, &licensed).unwrap();
    assert_eq!(
        found[0]["trade_licenses"],
        json!([{"subject": "Hostinská činnost", "kind": "R", "since": "2000-01-01", "until": null}])
    );
    let names = parse("rzp", "Škoda", &o, 200, &search_body(vec![subject()])).unwrap();
    assert_eq!(names[0]["address"], subject()["sidlo"]["textovaAdresa"]);
    assert_eq!(names[0]["type"], "trade_license_holder");
    assert_eq!(
        entity("rzp", "00177041", &o, 404, "{}"),
        Err("not_found".into())
    );
    assert_eq!(
        plan_op("rzp", "entity", "1", &o),
        error("Invalid IČO: \"1\"")
    );
}

#[test]
fn justice_cz_reads_the_register_search_page() {
    let o = opts(None);
    let r = request("justice_cz", "00177041", &o);
    assert_eq!(
        r.url,
        "https://or.justice.cz/ias/ui/rejstrik-$firma?ico=00177041"
    );
    let r = request("justice_cz", "Škoda Auto", &o);
    assert_eq!(
        r.url,
        "https://or.justice.cz/ias/ui/rejstrik-$firma?nazev=%C5%A0koda+Auto"
    );
    let found = parse(
        "justice_cz",
        "00177041",
        &o,
        200,
        &fixture("justice_ico.html"),
    )
    .unwrap();
    assert_eq!(
        found,
        vec![json!({
            "id": "00177041",
            "name": "Škoda Auto a.s.",
            "ico": "00177041",
            "file_number": "B 332 vedená u Městského soudu v Praze",
            "address": "tř. Václava Klementa 869, Mladá Boleslav II, 293 01 Mladá Boleslav",
            "subject_id": "47718",
            "provider": "justice_cz",
            "source_url": "https://or.justice.cz/ias/ui/rejstrik-firma.vysledky?subjektId=47718",
        })]
    );
    let names = parse(
        "justice_cz",
        "Škoda Auto",
        &o,
        200,
        &fixture("justice_name.html"),
    )
    .unwrap();
    let listed: Vec<&str> = names.iter().map(|e| e["name"].as_str().unwrap()).collect();
    assert_eq!(listed, ["Škoda Auto a.s.", "Škoda Auto Vysoká škola z.ú."]);
    assert!(names
        .iter()
        .all(|e| e["ico"].as_str().is_some_and(|i| i.len() == 8)));
    let e = entity(
        "justice_cz",
        "00177041",
        &o,
        200,
        &fixture("justice_ico.html"),
    )
    .unwrap();
    assert_eq!(e["subject_id"], "47718");
    assert_eq!(
        entity(
            "justice_cz",
            "12345678",
            &o,
            200,
            &fixture("justice_ico.html")
        ),
        Err("not_found".into())
    );
    assert_eq!(
        plan_op("justice_cz", "entity", "Škoda", &o),
        error("Invalid IČO: \"Škoda\"")
    );
    assert_eq!(
        parse("justice_cz", "Škoda", &o, 503, "down"),
        Err("Search failed: http_status 503".into())
    );
    assert_eq!(
        parse("justice_cz", "Škoda", &o, 200, "<html></html>"),
        Ok(vec![])
    );
}

#[test]
fn cuzk_lists_the_wms_layers_matching_the_query() {
    let o = opts(None);
    let r = request("cuzk", "KN", &o);
    assert_eq!(
        r.url,
        "https://services.cuzk.cz/wms/wms.asp?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetCapabilities"
    );
    let found = parse("cuzk", "kn", &o, 200, &fixture("cuzk_capabilities.xml")).unwrap();
    let names: Vec<&str> = found
        .iter()
        .map(|e| e["layer_name"].as_str().unwrap())
        .collect();
    assert_eq!(names, ["KN", "RST_KN", "KN_I", "RST_KN_I"]);
    assert_eq!(
        found[1],
        json!({"id": "wms_layer_RST_KN", "name": "WMS Layer: RST_KN", "provider": "cuzk",
               "type": "wms_layer", "layer_name": "RST_KN",
               "source_url": "https://services.cuzk.cz/wms/wms.asp"})
    );
    let e = entity(
        "cuzk",
        "wms_capabilities",
        &o,
        200,
        &fixture("cuzk_capabilities.xml"),
    )
    .unwrap();
    assert_eq!(e["capabilities"]["title"], "WMS Katastrální mapy");
    assert_eq!(
        e["capabilities"]["abstract"],
        "WMS pro katastrální mapy - ČÚZK"
    );
    assert_eq!(e["capabilities"]["layer_count"], 107);
    assert_eq!(
        plan_op("cuzk", "entity", "parcel_1", &o),
        error("not_found")
    );
    assert_eq!(
        parse("cuzk", "kn", &o, 200, "not xml"),
        Err("parse: not XML".into())
    );
    let Plan::Done { results } = plan_op("cuzk", "documents", "wms_capabilities", &o) else {
        panic!()
    };
    assert_eq!(results[0]["url"], "https://services.cuzk.cz/wms/wms.asp");
}

#[test]
fn sec_edgar_searches_a_cik_or_the_ticker_list() {
    let o = opts(None);
    let r = request("sec_edgar", "320193", &o);
    assert_eq!(
        r.url,
        "https://data.sec.gov/api/xbrl/companyfacts/CIK0000320193.json"
    );
    assert!(r
        .headers
        .contains(&("User-Agent".into(), "Sig-OSINT-Client/1.0.0".into())));
    let ua = Options {
        env: [(
            "SIG_SEC_USER_AGENT".to_string(),
            "Example admin@example.org".to_string(),
        )]
        .into(),
        ..Options::default()
    };
    assert!(request("sec_edgar", "320193", &ua)
        .headers
        .contains(&("User-Agent".into(), "Example admin@example.org".into())));
    let facts = json!({"entityName": "Apple Inc.", "cik": 320193}).to_string();
    assert_eq!(
        parse("sec_edgar", "320193", &o, 200, &facts).unwrap(),
        vec![
            json!({"id": "320193", "name": "Apple Inc.", "provider": "sec_edgar", "cik": 320193,
                    "type": "public_company",
                    "source_url": "https://data.sec.gov/api/xbrl/companyfacts/CIK0000320193.json"})
        ]
    );
    // any failure of a CIK lookup is no result
    assert_eq!(parse("sec_edgar", "320193", &o, 404, "{}"), Ok(vec![]));
    assert_eq!(parse("sec_edgar", "320193", &o, 0, "refused"), Ok(vec![]));

    let tickers = json!({
        "0": {"cik_str": 320193, "ticker": "AAPL", "title": "Apple Inc."},
        "2": {"cik_str": 1, "ticker": "APLE", "title": "Apple Hospitality REIT, Inc."},
        "10": {"cik_str": 789019, "ticker": "MSFT", "title": "MICROSOFT CORP"}
    })
    .to_string();
    assert_eq!(
        request("sec_edgar", "apple", &o).url,
        "https://www.sec.gov/files/company_tickers.json"
    );
    let found = parse("sec_edgar", "apple, inc", &o, 200, &tickers).unwrap();
    assert_eq!(found.len(), 1);
    assert_eq!(
        found[0],
        json!({"id": "320193", "name": "Apple Inc.", "provider": "sec_edgar", "cik": 320193,
               "ticker": "AAPL", "type": "public_company",
               "source_url": "https://data.sec.gov/api/xbrl/companyfacts/CIK0000320193.json"})
    );
    assert_eq!(
        parse("sec_edgar", "msft", &o, 200, &tickers).unwrap()[0]["cik"],
        789019
    );
    assert_eq!(
        parse("sec_edgar", "apple", &opts(Some(1)), 200, &tickers)
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        parse("sec_edgar", "apple", &o, 200, &tickers)
            .unwrap()
            .len(),
        2
    );
    assert_eq!(
        parse("sec_edgar", "apple", &o, 403, "{}"),
        Err("Company search failed: http_status 403".into())
    );
}

#[test]
fn sec_edgar_entity_documents_and_errors() {
    let o = opts(None);
    assert_eq!(
        entity("sec_edgar", "320193", &o, 404, "{}"),
        Err("not_found".into())
    );
    let err = entity("sec_edgar", "320193", &o, 403, "{}").unwrap_err();
    assert!(
        err.starts_with("Entity fetch failed: ") && err.contains("403"),
        "{err}"
    );
    let facts =
        json!({"entityName": "Apple Inc.", "cik": 320193, "fiscalYearEnd": "0926"}).to_string();
    let e = entity("sec_edgar", "320193", &o, 200, &facts).unwrap();
    assert_eq!(e["id"], "320193");
    assert_eq!(e["tickers"], json!([]));
    assert_eq!(e["fiscal_year_end"], "0926");

    let r = request_op("sec_edgar", "documents", "320193", &o);
    assert_eq!(r.url, "https://data.sec.gov/submissions/CIK0000320193.json");
    let submissions = json!({"filings": {"recent": {
        "form": ["10-K", "8-K"], "filingDate": ["2026-10-31", "2026-10-30"],
        "accessionNumber": ["0000320193-26-000105", "0000320193-26-000104"],
        "acceptanceDateTime": ["2026-10-31T06:01:36.000Z", "2026-10-30T16:30:12.000Z"],
        "primaryDocument": ["aapl-20260926.htm", "aapl-8k.htm"]}}})
    .to_string();
    let docs = parse_op("sec_edgar", "documents", "320193", &o, 200, &submissions).unwrap();
    assert_eq!(docs.len(), 2);
    assert_eq!(
        docs[0],
        json!({"id": "filing_0_320193", "title": "SEC Filing: 10-K - 2026-10-31",
               "type": "sec_filing", "provider": "sec_edgar", "entity_id": "320193",
               "form_type": "10-K", "filing_date": "2026-10-31",
               "accession_number": "0000320193-26-000105",
               "acceptance_datetime": "2026-10-31T06:01:36.000Z",
               "primary_document": "aapl-20260926.htm",
               "source_url": "https://www.sec.gov/Archives/edgar/data/0000320193/000032019326000105/aapl-20260926.htm"})
    );
    assert_eq!(
        parse_op(
            "sec_edgar",
            "documents",
            "320193",
            &opts(Some(1)),
            200,
            &submissions
        )
        .unwrap()
        .len(),
        1
    );
    assert_eq!(
        parse_op("sec_edgar", "documents", "320193", &o, 404, "{}"),
        Err("not_found".into())
    );
    let err = parse_op("sec_edgar", "documents", "320193", &o, 403, "{}").unwrap_err();
    assert!(
        err.starts_with("Submissions fetch failed: ") && err.contains("403"),
        "{err}"
    );
    assert_eq!(
        parse_op(
            "sec_edgar",
            "documents",
            "320193",
            &o,
            200,
            r#"{"filings": {}}"#
        ),
        Ok(vec![])
    );

    let subs = json!({"facts": {"us-gaap": {"Subsidiaries": {"units": {"pure": [{"val": "Sub A", "end": "2026-09-26"}, {"end": "2025-09-26"}]}}}}}).to_string();
    let rel = parse_op("sec_edgar", "relationships", "320193", &o, 200, &subs).unwrap();
    assert_eq!(rel.len(), 2);
    assert_eq!(rel[0]["to"], "Sub A");
    assert_eq!(rel[1]["to"], "Unknown Subsidiary");
    assert_eq!(
        parse_op("sec_edgar", "relationships", "320193", &o, 500, ""),
        Ok(vec![])
    );
}

#[test]
fn uk_companies_house_needs_its_key_before_anything_else() {
    let none_key = opts(None);
    for (op, q) in [
        ("search", ""),
        ("search", "Google UK"),
        ("entity", "08085233"),
        ("documents", "1"),
        ("relationships", "1"),
    ] {
        assert_eq!(
            plan_op("uk_companies_house", op, q, &none_key),
            error("api_key_missing"),
            "{op}"
        );
    }
    let empty_key = Options {
        env: [("UK_COMPANIES_HOUSE_API_KEY".to_string(), String::new())].into(),
        ..Options::default()
    };
    assert_eq!(
        plan("uk_companies_house", "Google UK", &empty_key),
        error("api_key_missing")
    );

    let key = Options {
        env: [(
            "UK_COMPANIES_HOUSE_API_KEY".to_string(),
            "test-key".to_string(),
        )]
        .into(),
        ..Options::default()
    };
    assert_eq!(plan("uk_companies_house", "  ", &key), error("Empty query"));
    let r = request("uk_companies_house", "Google UK", &key);
    assert_eq!(
        r.url,
        "https://api.company-information.service.gov.uk/search/companies?q=Google%20UK"
    );
    assert!(r
        .headers
        .contains(&("Authorization".into(), "Basic dGVzdC1rZXk6".into())));
    assert_eq!(
        parse(
            "uk_companies_house",
            "Google UK",
            &key,
            200,
            r#"{"items": []}"#
        ),
        Ok(vec![])
    );
    assert_eq!(
        parse(
            "uk_companies_house",
            "Google UK",
            &key,
            200,
            r#"{"total_results": 0}"#
        ),
        Ok(vec![])
    );
    let items = json!({"items": [{"company_number": "08085233", "title": "GOOGLE UK LIMITED",
        "company_status": "active", "company_type": "ltd", "date_of_creation": "2012-05-30",
        "address": {"premises": "Belgrave House", "address_line_1": "76 Buckingham Palace Road",
                    "address_line_2": "", "locality": "London", "postal_code": "SW1W 9TQ"},
        "description": "08085233 - Incorporated on 30 May 2012"}]})
    .to_string();
    assert_eq!(
        parse("uk_companies_house", "Google UK", &key, 200, &items).unwrap(),
        vec![
            json!({"id": "08085233", "name": "GOOGLE UK LIMITED", "provider": "uk_companies_house",
                    "company_number": "08085233", "company_status": "active", "company_type": "ltd",
                    "date_of_creation": "2012-05-30",
                    "address": "Belgrave House, 76 Buckingham Palace Road, London, SW1W 9TQ",
                    "description": "08085233 - Incorporated on 30 May 2012",
                    "source_url": "https://api.company-information.service.gov.uk/company/08085233"})
        ]
    );
    for (status, e) in [
        (401, "Invalid API key"),
        (403, "API access forbidden"),
        (429, "Rate limit exceeded"),
    ] {
        assert_eq!(
            parse("uk_companies_house", "x", &key, status, "{}"),
            Err(e.into())
        );
    }
    assert_eq!(
        entity("uk_companies_house", "1", &key, 404, "{}"),
        Err("Company not found".into())
    );
    let company = json!({"company_number": "08085233", "company_name": "GOOGLE UK LIMITED",
        "registered_office_address": {"locality": "London"}})
    .to_string();
    let e = entity("uk_companies_house", "08085233", &key, 200, &company).unwrap();
    assert_eq!(e["registered_office_address"], "London");
    assert_eq!(e["sic_codes"], json!([]));
    let officers = json!({"items": [{"name": "DOE, Jane", "officer_role": "director",
        "links": {"officer": {"appointments": "/officers/abc/appointments"}}}]})
    .to_string();
    let docs = parse_op(
        "uk_companies_house",
        "documents",
        "08085233",
        &key,
        200,
        &officers,
    )
    .unwrap();
    assert_eq!(docs[0]["id"], "officer_/officers/abc/appointments");
    assert_eq!(docs[0]["title"], "Officer: DOE, Jane");
    assert_eq!(
        parse_op("uk_companies_house", "documents", "1", &key, 404, "{}"),
        Ok(vec![])
    );
    let psc = json!({"items": [{"name_elements": {"forename": "Jane", "surname": "Doe"},
        "natures_of_control": ["ownership-of-shares-75-to-100-percent"]}]})
    .to_string();
    let rel = parse_op("uk_companies_house", "relationships", "1", &key, 200, &psc).unwrap();
    assert_eq!(rel[0]["to"], "Jane Doe");
    assert_eq!(
        parse_op(
            "uk_companies_house",
            "relationships",
            "1",
            &key,
            0,
            "refused"
        ),
        Ok(vec![])
    );
}

#[test]
fn stubs_answer_nothing_and_never_invent_a_record() {
    let reg = registry();
    let o = opts(None);
    let cnb = reg.get("cnb").unwrap();
    assert!(!cnb.live);
    for op in ["search", "relationships", "documents"] {
        assert_eq!(search::plan(cnb, op, "anything", &o), none());
    }
    assert_eq!(search::plan(cnb, "entity", "x", &o), error("not_found"));
    assert_eq!(
        search::plan(cnb, "nope", "x", &o),
        error("unknown operation: nope")
    );
}

#[test]
fn the_live_providers_are_the_nine_the_elixir_tree_declares() {
    let live: Vec<String> = registry().live().map(|p| p.id.clone()).collect();
    assert_eq!(
        live,
        [
            "ares",
            "ares_business",
            "cuzk",
            "dph",
            "justice_cz",
            "res",
            "rzp",
            "sec_edgar",
            "uk_companies_house"
        ]
    );
}
