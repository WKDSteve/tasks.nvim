-- TESTS/tasks_message_cut_spec.lua -- a foreign word that is cut for a message is cut between two characters. What is
-- judged is the message as the engine makes it: `contract.encode` would hide half a character behind U+FFFD, the text
-- output of the CLI hands it on as it is.

---@diagnostic disable: need-check-nil
-- Why: a value is bound with ok() in the same body, so a nil fails the spec at that line.

return function(H)
  local eq, ok, has = H.eq, H.ok, H.has
  local valid_utf8 = require("tasks_nvim.code_ref").valid_utf8
  local EURO = "\226\130\172"
  local root = vim.fs.normalize(vim.fn.tempname())
  vim.fn.mkdir(root .. "/demo.nvim/ROADMAP/tasks", "p")

  ---`make` gets a long word and gives the message that names it. Three words, shifted by a byte each: whatever the
  ---limit is, it lies within a character in two of them.
  ---@param name string
  ---@param limit integer
  ---@param make fun(word: string): string
  local function whole(name, limit, make)
    for pad = 0, 2 do
      local word = ("a"):rep(pad) .. EURO:rep(150)
      local text = make(word)
      local what = ("%s, %d in front"):format(name, pad)
      ok(type(text) == "string" and text:find(EURO, 1, true), what .. ": names the word")
      ok(valid_utf8(text), what .. ": no half character")
      local shown = #(text:gsub("[^\128-\255]", ""))
      eq(shown, limit - pad - (limit - pad) % 3, what .. ": as much as fits")
    end
  end

  local passed, err = pcall(function()
    local ops = require("tasks_nvim.ops")
    for op, fields in pairs({
      path_from_draft = { text = "x" },
      contacts_import = { text = "x", as = "csv" },
    }) do
      whole(op .. ", the area", 80, function(word)
        -- within the limit for a value of a request (characters), over the one of the message (bytes)
        local asked = vim.tbl_extend("force", { op = op, area = word:sub(1, #word - 150) }, fields)
        local doc = ops.run({ ops = { asked }, dry_run = true }, { root = root })
        local said = doc.results[1].error.message
        has(said, "unknown area: ")
        return said
      end)
    end

    whole("contacts, a column", 40, function(word)
      local _, messages =
        require("tasks_nvim.contacts_io").parse_csv("name," .. word .. "\nAda,x\n")
      return table.concat(messages, "\n")
    end)

    whole("contacts, the version of a vCard", 10, function(word)
      local records = require("tasks_nvim.contacts_io").parse_vcf(
        "BEGIN:VCARD\r\nVERSION:" .. word .. "\r\nFN:Ada\r\nEND:VCARD\r\n"
      )
      return table.concat(records[1].problems, "\n")
    end)

    whole("review, why there is no summary", 200, function(word)
      local _, why = require("tasks_nvim.review").handoff_summary({ summary_error = word })
      return why
    end)

    whole("check, the class of a checklist", 40, function(word)
      H.write(root .. "/_list-x/list.md", "---\ntitle: X\nclass: " .. word .. "\n---\n")
      local out = {}
      require("tasks_nvim.cli").run({ "check", "--vault=" .. root }, {
        out = function(t)
          out[#out + 1] = t
        end,
        err = function(t)
          out[#out + 1] = t
        end,
      })
      local line = table.concat(out):match("[^\n]*checklist%-bad%-class[^\n]*")
      ok(line, "check: names the list")
      return line
    end)

    whole("ics, a time zone", 64, function(word)
      local _, report = require("tasks_nvim.ics_io").to_blocks(table.concat({
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "BEGIN:VEVENT",
        "UID:a",
        "DTSTART;TZID=" .. word .. ":20261203T090000",
        "DTEND;TZID=" .. word .. ":20261203T100000",
        "END:VEVENT",
        "END:VCALENDAR",
        "",
      }, "\r\n"))
      return table.concat(report.messages, "\n")
    end)

    H.write(root .. "/ai/control.secret", ("0123456789abcdef"):rep(4))
    whole("agent, the refusal of ai-desktop", 300, function(word)
      local said
      require("tasks_nvim.agent").confirm_run({ port = 1, instance = "i" }, "job1", function(e)
        said = e
      end, {
        config_dir = root .. "/ai",
        -- nothing is asked over the network
        request = function(_, method, _, _, _, cb)
          if method == "GET" then
            cb(nil, { status = 200, body = '{"app":"ai-desktop","instance":"i"}' })
          else
            cb(nil, { status = 500, body = vim.json.encode({ error = { message = word } }) })
          end
        end,
      })
      has(said, "did not run the job (500): ")
      return said
    end)
  end)
  vim.fn.delete(root, "rf")
  if not passed then
    error(err, 0)
  end
end
