#!/bin/sh
# A stand-in for the AlgoGlyph MCP server in sig-cli's tests (tests/support/mod.rs), for the runs
# that need an order where the real server is absent (a hosted CI runner): newline-delimited
# JSON-RPC 2.0 over stdio, `initialize` and one tool, algoglyph_topological-sort (Kahn's
# algorithm, the lowest ready vertex first). tests/e2e.rs runs the real server.
#   FAKE_ALGOGLYPH  reversed (a wrong order), cycle (claims a cycle), rpc-error, tool-error,
#                   text (the result as text content) or exit (no answer at all)
mode="${FAKE_ALGOGLYPH:-ok}"
while IFS= read -r line; do
  id="$(printf '%s\n' "$line" | sed -n 's/.*"id":\([0-9][0-9]*\).*/\1/p')"
  case "$line" in
    *'"method":"initialize"'*)
      [ "$mode" = exit ] && exit 0
      printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"2025-06-18",%s}}\n' \
        "$id" '"serverInfo":{"name":"algoglyph-fake","version":"0.0.0"}'
      ;;
    *'"method":"tools/call"'*)
      printf '%s\n' "$line" | awk -v id="$id" -v mode="$mode" '
        {
          n = 0
          if (match($0, /"vertices":[0-9]+/)) n = substr($0, RSTART + 11, RLENGTH - 11) + 0
          s = $0
          sub(/.*"edges":\[/, "", s)
          if (substr(s, 1, 1) == "]") s = ""; else s = substr(s, 1, index(s, "]]"))
          gsub(/[^0-9]+/, " ", s)
          m = split(s, e, " ")
          for (k = 1; k < m; k += 2) {
            indeg[e[k + 1] + 0]++
            adj[e[k] + 0] = adj[e[k] + 0] " " e[k + 1]
          }
          order = ""
          done = 0
          while (done < n) {
            pick = -1
            for (i = 0; i < n; i++) if (!(i in used) && indeg[i] + 0 == 0) { pick = i; break }
            if (pick < 0) break
            used[pick] = 1
            done++
            if (order == "") order = pick
            else if (mode == "reversed") order = pick "," order
            else order = order "," pick
            c = split(adj[pick], nb, " ")
            for (j = 1; j <= c; j++) indeg[nb[j] + 0]--
          }
          head = "{\"jsonrpc\":\"2.0\",\"id\":" id ","
          if (mode == "rpc-error") {
            print head "\"error\":{\"code\":-32603,\"message\":\"fake failure\"}}"
          } else if (mode == "tool-error") {
            fail = "[{\"type\":\"text\",\"text\":\"fake\"}]"
            print head "\"result\":{\"isError\":true,\"content\":" fail "}}"
          } else if (done < n || mode == "cycle") {
            print head "\"result\":{\"structuredContent\":{\"acyclic\":false,\"cycle\":[]}}}"
          } else if (mode == "text") {
            body = "{\\\"order\\\":[" order "],\\\"acyclic\\\":true}"
            print head "\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"" body "\"}]}}"
          } else {
            body = "{\"order\":[" order "],\"acyclic\":true}"
            print head "\"result\":{\"structuredContent\":" body "}}"
          }
        }'
      ;;
  esac
done
