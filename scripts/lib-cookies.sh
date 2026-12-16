# shellcheck shell=bash
# merge_remote_cookies <local-file> <remote-file> <service-user>
#
# Merge a Netscape cookies export into the server's cookies file. Cookies of
# the sites in the local file replace that site's cookies on the server; every
# other site's cookies stay. Needs SSH_HOST. An admin SSH login goes through
# sudo, the service user's own login does not.
merge_remote_cookies() {
    local local_file=$1 remote_file=$2 service_user=$3
    local ssh_user tmp_remote
    local -a as_root=()

    if ! awk -F '\t' 'NF >= 7 { found = 1 } END { exit !found }' "$local_file"; then
        echo "ERROR: no Netscape-format cookies in $local_file" >&2
        return 1
    fi

    ssh_user="$(ssh "$SSH_HOST" 'id -un')" || return 1
    [[ "$ssh_user" == "$service_user" ]] || as_root=(sudo)

    tmp_remote="$(ssh "$SSH_HOST" 'mktemp /tmp/sushe-cookies-XXXXXX')" || return 1
    if ! scp -q "$local_file" "$SSH_HOST:$tmp_remote"; then
        # shellcheck disable=SC2029 # the path comes from the remote mktemp.
        ssh "$SSH_HOST" "rm -f $tmp_remote" || true
        return 1
    fi

    # shellcheck disable=SC2029 # arguments are expanded locally on purpose.
    ssh "$SSH_HOST" ${as_root[@]+"${as_root[@]}"} bash -s -- "$tmp_remote" "$remote_file" "$service_user" <<'REMOTE'
set -euo pipefail
uploaded=$1
target=$2
service_user=$3
dir="$(dirname "$target")"
merged=""
trap 'rm -f "$uploaded" ${merged:+"$merged"}' EXIT

if [[ "$(id -u)" -eq 0 ]]; then
    install -d -o "$service_user" -g "$service_user" -m 0700 "$dir"
else
    install -d -m 0700 "$dir"
fi

merged="$(mktemp "$dir/.cookies.XXXXXX")"
existing=/dev/null
[[ ! -f "$target" ]] || existing="$target"

awk -F '\t' '
function host(domain) {
    sub(/^#HttpOnly_/, "", domain)
    sub(/^\./, "", domain)
    return tolower(domain)
}
function replaced(domain) {
    while (domain != "") {
        if (domain in updated) return 1
        if (!sub(/^[^.]*\./, "", domain)) return 0
    }
    return 0
}
BEGIN { print "# Netscape HTTP Cookie File" }
{ sub(/\r$/, "") }
NF < 7 { next }
FILENAME == ARGV[1] { updated[host($1)] = 1; fresh[++count] = $0; next }
!replaced(host($1)) { print }
END { for (i = 1; i <= count; i++) print fresh[i] }
' "$uploaded" "$existing" > "$merged"

if [[ "$(id -u)" -eq 0 ]]; then
    chown "$service_user:$service_user" "$merged"
fi
chmod 0600 "$merged"
mv -f "$merged" "$target"
merged=""
echo "    Cookies per site now on the server:"
awk -F '\t' 'NF >= 7 { sub(/^#HttpOnly_/, "", $1); sites[$1]++ } END { for (s in sites) print "      " s ": " sites[s] }' "$target" | sort
REMOTE
}
