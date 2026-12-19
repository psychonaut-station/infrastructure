# The flake inputs that changed between two flake.lock files, as a Markdown task list.
# jq -nr --slurpfile old <old flake.lock> --slurpfile new <new flake.lock> -f updated-inputs.jq

# Every input's locked source, keyed by its path from the root ("a/b" is input b of input a).
# An input that follows another is a list instead of a node's name, and locks nothing itself.
def locked_inputs:
  . as $lock
  | def walk_from($node; $prefix):
      $lock.nodes[$node].inputs // {}
      | to_entries[]
      | select(.value | type == "string")
      | ($prefix + [.key]) as $path
      | {key: ($path | join("/")), value: $lock.nodes[.value].locked},
        walk_from(.value; $path);
    [walk_from($lock.root; [])] | from_entries;

def short_rev: .rev // .narHash | .[:7];

def date: .lastModified | todate[:10];

def same_repository($a; $b):
  $a.type == "github" and $b.type == "github" and $a.owner == $b.owner and $a.repo == $b.repo;

# Linked to GitHub's compare page when both revisions are in the same repository
def change($old; $new):
  if same_repository($old; $new) then
    " - [`\($old | short_rev)`...`\($new | short_rev)`](https://github.com/\($new.owner)/\($new.repo)/compare/\($old.rev)...\($new.rev))"
  else
    " - `\($old | short_rev)` → `\($new | short_rev)`"
  end
  + " - \($old | date) → \($new | date)";

($old[0] | locked_inputs) as $before
| ($new[0] | locked_inputs) as $after
| ($before + $after | keys[]) as $name
| $before[$name] as $was
| $after[$name] as $is
| select($was != $is)
| "- [ ] \($name)"
  + (
    if $was == null then " - added at `\($is | short_rev)` - \($is | date)"
    elif $is == null then " - removed"
    else change($was; $is)
    end
  )
