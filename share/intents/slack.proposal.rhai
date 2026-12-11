// Steps of slack.proposal. Each takes and returns the run context. Host functions hold the
// facts and the draft and enforce the policy; a step can only stop the run (throw).

fn majordomus_start(ctx) {
    let r = mj_start();
    if r.exit != 0 { throw `majordomus start refused (exit ${r.exit})`; }
    ctx.task = r.task;
    ctx
}

fn sources_read(ctx) {
    ctx.facts = read_sources();
    if ctx.facts == 0 { throw "no source was readable under the grant"; }
    ctx
}

fn draft_compose(ctx) {
    let r = compose_draft();
    if !r.ok { throw `draft refused: ${r.reason}`; }
    ctx
}

fn draft_write(ctx) {
    let r = write_draft();
    if !r.ok { throw `draft not written: ${r.reason}`; }
    ctx.draft = r.path;
    ctx
}

fn majordomus_finish(ctx) {
    let r = mj_finish();
    if r.exit != 0 { throw `majordomus finish refused (exit ${r.exit})`; }
    ctx
}

fn ledger_commit(ctx) {
    let r = mj_commit();
    if r.exit != 0 { throw "ledger commit failed"; }
    ctx
}
