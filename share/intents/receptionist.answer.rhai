// Steps of receptionist.answer. Each takes and returns the run context. Host functions hold the
// facts and the draft and enforce the policy (which layers may be read for the audience, the
// flow of every cited fact); a step can only stop the run (throw).

fn majordomus_start(ctx) {
    let r = mj_start();
    if r.exit != 0 { throw `majordomus start refused (exit ${r.exit})`; }
    ctx.task = r.task;
    ctx
}

fn know_ask(ctx) {
    let r = ask_knowledge();
    if !r.ok { throw `knowledge not read: ${r.reason}`; }
    if r.facts == 0 {
        throw `no fact the audience may read answers the question (${r.refused} refused)`;
    }
    ctx.facts = r.facts;
    ctx
}

fn draft_compose(ctx) {
    let r = compose_reply();
    if !r.ok { throw `reply refused: ${r.reason}`; }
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
