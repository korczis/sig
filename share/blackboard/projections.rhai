// Optional projection rules in Rhai, beside the declared ones in projections.yaml.
// `sig bb project <id>` calls `project(doc)` with the document as a map: return a map (one
// row) or () to skip. The script sees only the document: no I/O, bounded operations.

fn project(doc) {
    if doc.kind != "task" {
        return ();
    }
    #{
        id: doc.id,
        open: doc.value.status != "done",
        claimed: doc.value.assigned_to != (),
        edits: doc.meta.rev,
        age_ms: doc.meta.updated_at - doc.meta.created_at,
    }
}
