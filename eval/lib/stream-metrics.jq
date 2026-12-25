# stream-metrics.jq — summarise a Claude Code headless transcript
# (claude -p --output-format stream-json --verbose [--include-hook-events]).
# Input: the transcript as an array of events. Usage:
#   jq -R 'fromjson? // empty' run.stream.jsonl | jq -s -f stream-metrics.jq
# Fields used (Claude Code 2.1): the final {"type":"result"} event (subtype, is_error, num_turns,
# duration_ms, duration_api_ms, total_cost_usd, usage{input_tokens, output_tokens,
# cache_creation_input_tokens, cache_read_input_tokens}, modelUsage, permission_denials), the
# {"type":"system","subtype":"init"} event (model, tools, plugins, skills) and assistant messages
# (tool_use blocks, per-message usage). Hook events (subtype hook_started / hook_response) appear
# only with --include-hook-events.
def num: if type == "number" then . else 0 end;
def usage_of: {input_tokens: (.input_tokens | num), output_tokens: (.output_tokens | num),
               cache_creation_input_tokens: (.cache_creation_input_tokens | num),
               cache_read_input_tokens: (.cache_read_input_tokens | num)};

(map(select(.type == "result")) | last) as $r
| (map(select(.type == "system" and .subtype == "init")) | first) as $init
| [ .[] | select(.type == "assistant") | .message | select(type == "object") ] as $msgs
| ($msgs | map(.content[]? | select(type == "object" and .type == "tool_use")) | unique_by(.id)) as $tools
| ($msgs | map(select(.id != null)) | unique_by(.id) | map(.usage // {} | usage_of)) as $musage
| [ .[] | select(.type == "system" and ((.subtype // "") | tostring | test("hook"))) ] as $hooks
| {
    session_id: ($r.session_id // $init.session_id // null),
    model: ($init.model // null),
    result_subtype: ($r.subtype // null),
    is_error: ($r.is_error // null),
    num_turns: ($r.num_turns // null),
    duration_ms: ($r.duration_ms // null),
    duration_api_ms: ($r.duration_api_ms // null),
    cost_usd: ($r.total_cost_usd // $r.cost_usd // null),
    usage: (if ($r.usage | type) == "object" then ($r.usage | usage_of)
            else ($musage | if length == 0 then null else
                    {input_tokens: (map(.input_tokens) | add), output_tokens: (map(.output_tokens) | add),
                     cache_creation_input_tokens: (map(.cache_creation_input_tokens) | add),
                     cache_read_input_tokens: (map(.cache_read_input_tokens) | add)} end) end),
    model_usage: ($r.modelUsage // null),
    permission_denials: (($r.permission_denials // []) | length),
    tool_calls_total: ($tools | length),
    tool_calls: ($tools | group_by(.name) | map({key: .[0].name, value: length}) | from_entries),
    skills_invoked: [ $tools[] | select(.name == "Skill") | (.input.skill // .input.command // .input.name // "?") ],
    aastack_commands: ([ $tools[] | select(.name == "Bash") | (.input.command // "" | tostring)
                         | select(test("(^|[ ;&|(])aastack |skills/aa-")) ] | length),
    hook_events: ($hooks | length),
    hook_responses: ($hooks | map(select(.subtype == "hook_response")) | length),
    hook_blocking: ($hooks | map(select(.subtype == "hook_response"
                     and (((.exit_code // .exitCode // 0) == 2) or ((.outcome // .decision // "") | tostring | test("block|error"; "i")))))
                   | length),
    plugins: ($init.plugins // null),
    init_tools: (($init.tools // []) | length),
    events: length
  }
