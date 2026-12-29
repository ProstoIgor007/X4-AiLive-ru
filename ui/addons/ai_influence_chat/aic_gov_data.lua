-- aic_gov_data.lua - generated Governor warrants; DO NOT EDIT BY HAND.
-- Source: tools/law/govprofiles.json; generator: python tools/lawgen.py.
-- Canonical source/template revision: c4a582b392a98fc6d1d1256b13ec2cf33c73c6f43358186df6efc00631fb5ca8
AI_Influence = AI_Influence or {}
AI_Influence.GOV = {
  build = {
    GB3 = true,
  },
  offices = {
    governor = {
      abbr = "GOV",
      title = "Governor",
      home = true,
      abroad = false,
      since = "GB3",
      job = "Civil authority: assigned civilian shipping, local trade and security requests.",
      civilian_orders = {
        move_to = "move within your sectors",
        hold = "hold position",
        automine = "mine",
        autotrade = "trade",
        prospect = "prospect",
      },
      clauses = {
        {
          n = 1,
          k = "D",
          t = "task assigned civilian ships within your sectors and their training during reviews: {civilian_orders}.",
          since = "GB3",
          enforced_by = { "GOV_VERBS", "GovFilterOrders" },
          id = "GOV 1",
          th = "bae971a4913cbaad7d57d68b96409f4c5a768dac03088beedeff05d67d706407",
        },
        {
          n = 2,
          k = "D",
          t = "retask up to {e_govShips} different civilian ships per review, one order per ship.",
          since = "GB3",
          enforced_by = { "GOV_MAX_PER_REVIEW", "GovFilterOrders" },
          id = "GOV 2",
          th = "67336f3b17020f80aa8d4438c5876b9185bba537df6b185bb34a14f39f7c1e63",
        },
        {
          n = 3,
          k = "R",
          t = "military help: what, where and why, within remit and repeat-request limits. Offering is neither filing a request nor dispatching a ship.",
          since = "GB3",
          enforced_by = { "GovReviewScope", "GovRequestDue" },
          id = "GOV 3",
          th = "9387196631649706da5525bdbbb71d7b066cb8b6faa5fe2bf4b6394c101a7b5d",
        },
        {
          n = 4,
          k = "N",
          t = "command fighters, warships or military officers, including those at your station. They answer to military command.",
          since = "GB3",
          enforced_by = { "GovIsMilitary", "GovFilterOrders" },
          id = "GOV 4",
          th = "8a9eb5a0dc4cd6412501731b287027144ab3b61ca3ef4cb9219ef59f0d718cfc",
        },
      },
    },
  },
  styles = {},
  profiles = {},
  revision = "c4a582b392a98fc6d1d1256b13ec2cf33c73c6f43358186df6efc00631fb5ca8",
}
if DebugError then DebugError("[AICHAT][OFFICES] aic_gov_data.lua loaded") end
