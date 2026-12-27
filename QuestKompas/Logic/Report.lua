-- /qk rapport: where the quest data falls short, found by comparing QuestieDB with what the
-- game itself shows. Each finding is also saved in QuestKompasDB.report, so it can be copied
-- out of the SavedVariables file and reported to QuestieDB.

local _, ns = ...
local Report = ns.NewModule("Report")

Report.ISSUE_UNKNOWN = "unknown"           -- the game offers a quest QuestieDB does not have
Report.ISSUE_NO_GIVER = "no_giver"         -- QuestieDB has it, but not where it starts
Report.ISSUE_REJECTED = "rejected"         -- the game offers it, our rules say it is not available
Report.ISSUE_REFUSED = "refused"           -- QuestieDB says who has it, and they did not
Report.ISSUE_NO_TURNIN = "no_turnin"       -- in the log, no known place to hand it in
Report.ISSUE_NO_OBJECTIVE = "no_objective" -- in the log, an objective with no known place

---@return table[] findings { questId, name, issue, detail?, uiMapId?, x?, y? }
function Report.Collect(playerMapId)
    local findings = {}
    local state = ns.PlayerState.state
    local ctx = ns.PlayerState.EligibilityContext()

    for questId, offer in pairs(ns.Offers.ForMap(playerMapId)) do
        if not state.activeSet[questId] and not state.completed[questId] then
            local record = ns.Database.Quest(questId)
            local finding = { questId = questId, name = offer.name, uiMapId = offer.uiMapId, x = offer.x, y = offer.y }
            if not record then
                finding.issue = Report.ISSUE_UNKNOWN
            elseif #ns.Locations.ForQuestGivers(record.startedBy) == 0 then
                finding.issue = Report.ISSUE_NO_GIVER
            else
                local ok, reasonKey = ns.Eligibility.Check(record, ctx)
                if not ok and reasonKey ~= "REASON_HIDDEN" then
                    finding.issue, finding.detail = Report.ISSUE_REJECTED, reasonKey
                end
            end
            if finding.issue then
                findings[#findings + 1] = finding
            end
        end
    end

    for questId, entry in pairs(state.active) do
        local record = ns.Database.Quest(questId)
        if record and not entry.failed then
            local name = entry.title or record.name
            if #ns.Locations.ForQuestGivers(record.finishedBy) == 0 then
                findings[#findings + 1] = { questId = questId, name = name, issue = Report.ISSUE_NO_TURNIN }
            end
            if not entry.ready then
                local matches = ns.Candidates.MatchObjectives(entry.objectives,
                    ns.Candidates.DatabaseObjectives(record))
                for _, match in ipairs(matches) do
                    if (match.text or #match.entries > 0) and #ns.Candidates.CollectPoints(match.entries) == 0 then
                        findings[#findings + 1] = { questId = questId, name = name,
                            issue = Report.ISSUE_NO_OBJECTIVE, detail = match.text }
                    end
                end
            end
        elseif not record then
            findings[#findings + 1] = { questId = questId, name = entry.title, issue = Report.ISSUE_UNKNOWN }
        end
    end

    table.sort(findings, function(a, b)
        if a.questId ~= b.questId then
            return a.questId < b.questId
        end
        return a.issue < b.issue
    end)
    return findings
end

--- Keeps findings in the account SavedVariables, keyed by quest and issue.
---@param saved table QuestKompasDB.report
function Report.Save(saved, findings, now)
    for _, finding in ipairs(findings) do
        saved[finding.questId .. ":" .. finding.issue] = {
            questId = finding.questId, name = finding.name, issue = finding.issue, detail = finding.detail,
            uiMapId = finding.uiMapId, x = finding.x, y = finding.y, seen = now, version = ns.version,
        }
    end
end
