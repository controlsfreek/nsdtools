#!/usr/bin/env bash
# Prepend one revision note to bin/fhm. The note is "BUILD<TAB>subject".
# If the newest note already uses this BUILD, replace it so a repeated
# commit-msg hook does not duplicate the line. Prints the note line.
#
#   stamp_fhm_revision.sh <fhm> <subject>
#   stamp_fhm_revision.sh --relevant <subject> <bin/fhm-diff> [staged-path...]
#     Exit 0 only when the commit changes fhm, not when it only bumps BUILD.
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)

fhm_subject_related() {
    local subject=$1
    [[ $subject =~ (^|[^[:alnum:]_])[fF][hH][mM]([^[:alnum:]_]|$) ]]
}

fhm_path_related() {
    case "$1" in
        tests/fhm.sh|tests/host_monitor.sh|lib/bash/stamp_fhm_build.sh|lib/bash/stamp_fhm_revision.sh|.githooks/commit-msg|.githooks/pre-commit)
            return 0
            ;;
    esac
    return 1
}

# A bin/fhm diff is a real fhm change when it edits more than BUILD or the note block.
fhm_diff_related() {
    local diff_file=$1
    [[ -s $diff_file ]] || return 1
    awk '
        BEGIN { found = 0 }
        /^(\+\+\+|---|diff |index |@@)/ { next }
        /^[+-]/ {
            line = substr($0, 2)
            sub(/\r$/, "", line)
            if (line ~ /^BUILD=[0-9]+$/) next
            if (line ~ /^# --- fhm revision notes ---$/) next
            if (line ~ /^# --- end fhm revision notes ---$/) next
            if (line ~ /^# [0-9]+\t/) next
            found = 1
            exit
        }
        END { exit found ? 0 : 1 }
    ' "$diff_file"
}

if [[ ${1:-} == --relevant ]]; then
    subject=${2:-}
    diff_file=${3:-}
    shift 3 || shift $#
    if fhm_subject_related "$subject" || fhm_diff_related "$diff_file"; then
        exit 0
    fi
    for path in "$@"; do
        if fhm_path_related "$path"; then
            exit 0
        fi
    done
    exit 1
fi

FHM=${1:-$ROOT_DIR/bin/fhm}
subject=${2:-}

subject=${subject//$'\r'/}
subject=${subject%%$'\n'*}
subject=${subject//$'\t'/ }
subject=${subject#'#'}
subject=${subject## }
subject=${subject%% }
subject=${subject//'# --- end fhm revision notes ---'/}

if [[ -z $subject ]]; then
    exit 0
fi

build=$(sed -n 's/^BUILD=\([0-9][0-9]*\)\r*$/\1/p' "$FHM" | head -n 1)
if [[ -z $build ]]; then
    printf 'BUILD= is missing from %s\n' "$FHM" >&2
    exit 1
fi

note="${build}"$'\t'"${subject}"
tmp=$FHM.tmp.$$
NOTE=$note BUILD_NUM=$build awk '
    function note_build(line, value) {
        value = line
        sub(/^# /, "", value)
        sub(/\t.*/, "", value)
        return value
    }
    BEGIN {
        note = ENVIRON["NOTE"]
        build = ENVIRON["BUILD_NUM"]
        saw_start = 0
        start = 0
        end = 0
        replaced = 0
    }
    {
        line = $0
        sub(/\r$/, "", line)
    }
    line == "# --- fhm revision notes ---" {
        saw_start = 1
        start = 1
        print line
        next
    }
    line == "# --- end fhm revision notes ---" {
        if (start && !replaced) {
            print "# " note
            replaced = 1
        }
        start = 0
        end = 1
        print line
        next
    }
    start && line ~ /^# / {
        if (!replaced && note_build(line) == build) {
            print "# " note
            replaced = 1
            next
        }
        if (!replaced) {
            print "# " note
            replaced = 1
        }
        print line
        next
    }
    { print line }
    END {
        if (!saw_start || !end || !replaced) {
            exit 2
        }
    }
' "$FHM" >"$tmp" || {
    status=$?
    rm -f -- "$tmp"
    if [[ $status -eq 2 ]]; then
        printf 'revision note markers are missing from %s\n' "$FHM" >&2
    fi
    exit 1
}
mv "$tmp" "$FHM"
printf '%s\n' "$note"
