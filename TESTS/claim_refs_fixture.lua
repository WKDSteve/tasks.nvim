-- TESTS/claim_refs_fixture.lua -- two machines for the specs of the shared claims (`tasks_nvim.claim_refs`): two clones
-- `a` and `b` of one bare origin, with three open tasks and `claims.json`. One commit and no global hooks: a git call
-- is dear on a loaded Windows machine. The pushes pass a hook that refuses what is no fast-forward.

---@diagnostic disable: need-check-nil, param-type-mismatch

return function(H)
  local eq = H.eq
  local X =
    dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/vault_remote_fixture.lua")(H)
  local git, F = X.git, X.F
  local claims = require("tasks_nvim.claims")
  local uv = vim.uv or vim.loop
  X.ONE, X.TWO, X.THREE = "lib.nvim/one", "lib.nvim/two", "lib.nvim/three"

  -- the same rule as a pre-push hook that guards a shared repository against a force push
  local HOOK = [[#!/bin/sh
zero=0000000000000000000000000000000000000000
while read -r local_ref local_sha remote_ref remote_sha; do
  [ "$local_sha" = "$zero" ] && continue
  [ "$remote_sha" = "$zero" ] && continue
  git merge-base --is-ancestor "$remote_sha" "$local_sha" 2>/dev/null || { echo "no fast-forward" >&2; exit 1; }
done
exit 0
]]

  local a, b, bare = F.vault(H), H.tmpdir() .. "/b", H.tmpdir() .. "/origin.git"
  local function configure(dir)
    local f = assert(io.open(dir .. "/.git/config", "a"))
    f:write("[core]\n\tautocrlf = false\n\thooksPath = " .. dir .. "/.git/hooks\n")
    f:write("[user]\n\tname = t\n\temail = t@example.org\n[commit]\n\tgpgsign = false\n")
    f:close()
    H.write(dir .. "/.git/hooks/pre-push", HOOK)
    uv.fs_chmod(dir .. "/.git/hooks/pre-push", 493)
  end
  local function run(dir, args)
    local out, code = git(dir, args)
    eq(code, 0, "git " .. table.concat(args, " ") .. ": " .. out)
  end
  run(a, { "init", "-q", "-b", "main" })
  configure(a)
  for _, slug in ipairs({ "one", "two", "three" }) do
    F.task(H, a, "lib.nvim", slug, F.meta(slug, "open"))
  end
  H.write(a .. "/claims.json", '{ "schema": 1, "share": "origin" }\n')
  assert(require("tasks_nvim.index").write_all({ root = a }))
  run(a, { "add", "." })
  run(a, { "commit", "-q", "-m", "seed" })
  run(a, { "clone", "-q", "--bare", a, bare })
  run(a, { "remote", "add", "origin", bare })
  run(a, { "clone", "-q", "-c", "core.autocrlf=false", bare, b })
  configure(b)
  X.a, X.b, X.bare = a, b, bare

  ---The claims origin holds, one ref a line.
  function X.on_origin()
    return (git(bare, { "for-each-ref", "--format=%(refname)", "refs/claims/" }))
  end

  ---No claim anywhere, as before the first one.
  function X.reset()
    for _, dir in ipairs({ a .. "/.git", b .. "/.git", bare }) do
      vim.fn.delete(dir .. "/refs/claims", "rf")
      vim.fn.delete(dir .. "/.claims", "rf")
    end
    require("tasks_nvim.claim_refs").take_problem()
  end

  ---A claim file of `by` on `dir`, begun `ago` seconds back, with `left` seconds to go.
  function X.claim_file(dir, id, by, ago, left)
    local now = claims.now()
    H.write(
      claims.path(dir, id),
      ('{\n  "by": "%s",\n  "since": "%s",\n  "until": "%s"\n}\n'):format(
        by,
        claims.add_seconds(now, -ago),
        claims.add_seconds(now, left)
      )
    )
  end

  return X
end
