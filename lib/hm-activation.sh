# shellcheck shell=bash
# Sourced in a private subshell by both Home Manager activation steps.
# shellcheck disable=SC2154 # Inputs supplied by hm-activation.nix
: "$mode" "$mergePatch" "$removeOrphanProfiles" "${current[@]}"
root="$HOME/.dsh/profiles"
manifest="$HOME/.dsh/.dsh-nix-managed-profiles"

refuse() {
	echo "programs.dsh: cannot safely update $1; check for local changes, symlinked paths or a missing baseline; back up and reconcile before retrying" >&2
	exit 1
}

exists() { [[ -e $1 || -L $1 ]]; }
regular() { [[ -f $1 && ! -L $1 ]]; }
for path in "$HOME/.dsh" "$root"; do
	if exists "$path"; then [[ -d $path && ! -L $path ]] || refuse "$path"; fi
done
if exists "$manifest"; then regular "$manifest" || refuse "$manifest"; fi

# Compare the stamp against the original profile name, not its lossy Nix
# store name (e.g. a space and a hyphen can map to the same suffix).
baseline() {
	local stamp="$2/.dsh-nix-stamp" old
	[[ -d $2 && ! -L $2 ]] && regular "$stamp" || return 1
	old=$(cat -- "$stamp") || return 1
	[[ $old =~ ^/nix/store/[a-z0-9]{32}-dsh-profile-[^/]+$ && -d $old ]] || return 1
	jq -e --arg name "$1" '.name == $name' "$old/package.json" >/dev/null || return 1
	printf '%s\n' "$old"
}

# The CLI rewrites this one root on boot. Do not accept arbitrary changes
# to its middle lines, or exclude files with the same name in subdirectories.
check_tree() {
	local old=$1 dir=$2 next=${3-} changes
	regular "$dir/cordis.patch.yml" && regular "$dir/cordis.yml" || return 1
	if exists "$dir/compatibility.json"; then regular "$dir/compatibility.json" || return 1; fi
	if ! cmp -s "$old/cordis.yml" "$dir/cordis.yml"; then
		# The CLI may have rewritten the root using the next artifact's template.
		if [[ -n $next ]] && cmp -s "$next/cordis.yml" "$dir/cordis.yml"; then
			:
		elif ! cmp -s "$dir/cordis.yml" - <<'DSH_ROOT'
# dsh profile root — an empty entry list. The tree is composed as patches:
# each bundle in package.json's dsh.profile.bundles, then cordis.patch.yml, then any
# --patch overlays. Edit cordis.patch.yml, not this file.
[]
DSH_ROOT
		then
			return 1
		fi
	fi
	changes=$(rsync --dry-run --delete --recursive --links --specials --devices \
		--checksum --itemize-changes --exclude=/.dsh-nix-stamp --exclude=/cordis.yml \
		--exclude=/cordis.patch.yml --exclude=/compatibility.json -- "$old/" "$dir/") || return 1
	[[ -z $changes ]]
}

# Version exemptions are local, keyed by exact package and runtime versions.
# Do not expand their scope or silently remove them with a retired profile.
same_grants() {
	if exists "$1/compatibility.json"; then
		regular "$1/compatibility.json" && cmp -s "$1/compatibility.json" "$2/compatibility.json"
	else
		! exists "$2/compatibility.json"
	fi
}

# Copy one-sided edits byte for byte, preserving even opaque YAML tags.
# Only concurrent edits to the same file require a structural merge.
resolve_patch() {
	local base="$1/cordis.patch.yml" user="$2/cordis.patch.yml" next="$3/cordis.patch.yml"
	check_tree "$1" "$2" "$3" || return 1
	if cmp -s "$base" "$user"; then
		cat "$next"
	elif cmp -s "$base" "$next" || cmp -s "$user" "$next"; then
		cat "$user"
	else
		"$mergePatch" "$base" "$user" "$next"
	fi
}

# Never overwrite an interrupted swap or a directory created by another writer.
move() { mv -T --update=none-fail -- "$1" "$2"; }
manage_profile() (
	local name=$1 dir=$2 next=$3 old='' previous="$root/.$1.previous" stage
	if exists "$previous"; then
		# Interrupted after moving the old tree away. Never replace a second
		# copy or adopt a backup unless it belongs to this exact profile.
		if exists "$dir"; then refuse "$previous"; fi
		baseline "$name" "$previous" >/dev/null || refuse "$previous"
		if [[ $mode == check ]]; then dir=$previous; else move "$previous" "$dir"; fi
	fi
	if exists "$dir"; then
		old=$(baseline "$name" "$dir") || refuse "$dir"
		if [[ $old == "$next" ]]; then return 0; fi
	fi
	if [[ $mode == check ]]; then
		if [[ -n $old ]]; then resolve_patch "$old" "$dir" "$next" >/dev/null || refuse "$dir"; fi
		return 0
	fi

	mkdir -p -- "$root"
	stage=$(mktemp -d "$root/.$name.staging.XXXXXX")
	trap 'rm -rf -- "$stage"' EXIT
	cp -a -- "$next/." "$stage/"
	chmod -R u+w "$stage"
	chmod 700 "$stage"
	chmod 600 "$stage/cordis.patch.yml"
	printf '%s\n' "$next" >"$stage/.dsh-nix-stamp"
	if [[ -z $old ]]; then
		move "$stage" "$dir"
		return 0
	fi
	resolve_patch "$old" "$dir" "$next" >"$stage/cordis.patch.yml" || refuse "$dir"
	if exists "$dir/compatibility.json"; then
		install -m 600 -- "$dir/compatibility.json" "$stage/compatibility.json"
	fi
	move "$dir" "$previous"
	# Recheck the actual displaced tree, not just the preflight snapshot.
	if [[ $(baseline "$name" "$previous") == "$old" ]] &&
		same_grants "$previous" "$stage" &&
		resolve_patch "$old" "$previous" "$next" | cmp -s - "$stage/cordis.patch.yml" &&
		move "$stage" "$dir"; then
		rm -rf -- "$previous"
	else
		move "$previous" "$dir" || echo "programs.dsh: backup retained at $previous" >&2
		refuse "$dir"
	fi
)

pristine() {
	local old
	old=$(baseline "$1" "$2") && ! exists "$2/compatibility.json" && check_tree "$old" "$2" &&
		cmp -s "$old/cordis.patch.yml" "$2/cordis.patch.yml"
}

update_manifest() (
	local name active dir previous tmp
	local -a retained=()
	if [[ -f $manifest ]]; then
		while IFS= read -r name || [[ -n $name ]]; do
			case $name in '' | . | .. | node_modules | *[/\\]* | *[[:cntrl:]]*) continue ;; esac
			for active in "${current[@]}"; do
				if [[ $name == "$active" ]]; then continue 2; fi
			done
			dir="$root/$name"
			previous="$root/.$name.previous"
			if ! exists "$dir" && ! exists "$previous"; then continue; fi
			if [[ $removeOrphanProfiles == 1 ]] && ! exists "$previous" && pristine "$name" "$dir"; then
				move "$dir" "$previous"
				if pristine "$name" "$previous"; then
					rm -rf -- "$previous"
					continue
				fi
				move "$previous" "$dir"
			fi
			echo "programs.dsh: keeping orphan profile $dir" >&2
			retained+=("$name")
		done <"$manifest"
	fi
	mkdir -p -- "$HOME/.dsh"
	tmp=$(mktemp "$manifest.XXXXXX")
	trap 'rm -f -- "$tmp"' EXIT
	for name in "${current[@]}" "${retained[@]}"; do printf '%s\n' "$name"; done >"$tmp"
	if ! cmp -s "$tmp" "$manifest"; then mv -T -- "$tmp" "$manifest"; fi
)
