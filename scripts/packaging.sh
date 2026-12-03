#!/usr/bin/env bash
set -euo pipefail
shopt -s inherit_errexit

source=${1:?packaging.sh: name the source tree to package}

self_dir=$(dirname "$0")

dpkg_expands_this_one_not_the_shell='$'

needs=$(mktemp)
spoken=$(mktemp)
trap 'rm -f "$needs" "$spoken"' EXIT
: > "$needs"

install_lists() {
  find "$source/components" "$source/tools" -type f -name '*.install' | sort
}

class_name() {
  awk -F- '{ out = ""; for (i = 1; i <= NF; i++) out = out toupper(substr($i, 1, 1)) substr($i, 2); print out }' <<< "$1"
}

installed_files() {
  install_lists | xargs cat | awk -v src="$source" '$1 !~ /^build\// { print src "/" $1 }'
}

clauses_spoken() {
  { install_lists; installed_files; } | xargs grep -H '' | awk -v src="$source" '
    {
      sep = index($0, ":")
      file = substr($0, 1, sep - 1)
      line = substr($0, sep + 1)
    }
    file ~ /\.install$/ && line !~ /^build\// {
      pkg = file; sub(/^.*\//, "", pkg); sub(/\.install$/, "", pkg)
      split(line, f, " ")
      owner[src "/" f[1]] = pkg
      next
    }
    {
      while (match(line, /(parse|format) [a-z-]+\.schema\.json/)) {
        split(substr(line, RSTART, RLENGTH), s, " ")
        sub(/\.schema\.json$/, "", s[2])
        print owner[file], s[1], s[2]
        line = substr(line, RSTART + RLENGTH)
      }
    }'
}

defs_needed() {
  awk '
    /defs\.schema\.json/ && FILENAME !~ /\/defs\.schema\.json$/ {
      c = FILENAME; sub(/^.*\//, "", c); sub(/\.schema\.json$/, "", c)
      print "gettoken-contract-" c, "gettoken-contract-defs"
      nextfile
    }' "$source"/contracts/*.schema.json
}

requests_formatted() { awk '$2 == "format" && $3 ~ /-request$/ { print $3 }' "$spoken" | sort -u; }
programs_spoken() { awk '{ print $1, "gettoken-" $2 }' "$spoken"; }
contracts_formatted() { awk '$2 == "format" { print $1, "gettoken-contract-" $3 }' "$spoken"; }

contracts_parsed() {
  awk 'NR == FNR { formatted[$1] = 1; next }
    $2 == "parse" && !($3 in formatted) { print $1, "gettoken-contract-" $3 }' <(requests_formatted) "$spoken"
}

request_consumers() {
  awk 'NR == FNR { formatted[$1] = 1; next }
    $2 == "parse" && ($3 in formatted) { print "gettoken-contract-" $3, $1 }' <(requests_formatted) "$spoken"
}

all_needs() {
  {
    defs_needed
    programs_spoken
    contracts_formatted
    contracts_parsed
    request_consumers
  } | sort -u | awk '
    { needed[$1] = needed[$1] " " $2 }
    END { for (pkg in needed) print pkg needed[pkg] }
  '
}

needed_by() {
  awk -v want="$1" '$1 == want { for (i = 2; i <= NF; i++) print $i }' "$needs"
}

stated_by_the_tool() {
  find "$source/components" "$source/tools" -type f -name control.in -exec awk -v want="$1" '
    $1 == "Package:" { package = $2 }
    /^[A-Za-z-]+:/ { depends = ($1 == "Depends:") }
    package == want && depends {
      listed = $0
      sub(/^Depends:/, "", listed)
      sub(/@DEPENDS@:.*$/, "", listed)
      n = split(listed, stated, /[[:space:],]+/)
      for (i = 1; i <= n; i++) if (stated[i] ~ /^[a-z][a-z0-9+.-]*$/) print stated[i]
    }' {} +
}

clauses_spoken > "$spoken"
all_needs > "$needs"

for fmt in ${PACKAGE_FORMATS:?packaging.sh: name the PACKAGE_FORMATS to package for}; do
  case "$fmt" in
    deb)
      rm -rf "$source/debian"
      cp -a "$self_dir/debian" "$source/debian"
      find "$source/components" "$source/tools" -type f \( -name '*.install' -o -name '*.manpages' -o -name '*.docs' -o -name '*.postrm' \) | while read -r said_by_the_tool; do
        cp -p "$said_by_the_tool" "$source/debian/"
      done

      mv "$source/debian/control.in" "$source/debian/control"
      find "$source/components" "$source/tools" -type f -name control.in | sort | while read -r said_by_the_tool; do
        printf '\n'
        cat "$said_by_the_tool"
      done >> "$source/debian/control"

      for schema in "$source"/contracts/*.schema.json; do
        package="gettoken-contract-$(basename "$schema" .schema.json)"
        printf 'contracts/%s usr/share/gettoken/contracts\n' "$(basename "$schema")" > "$source/debian/$package.install"
        {
          printf '\nPackage: %s\nArchitecture: all\n' "$package"
          printf 'Depends: %s{misc:Depends}@DEPENDS@:%s\n' "$dpkg_expands_this_one_not_the_shell" "$package"
          printf 'Description: token broker for AI agents - the %s contract\n' "$(basename "$schema" .schema.json)"
          jq -r '.description' "$schema" | fold -s -w 78 | sed 's/^/ /; s/[[:space:]]*$//'
        } >> "$source/debian/control"
      done

      awk -v needs="$needs" '
        BEGIN {
          while ((getline line < needs) > 0) {
            n = split(line, f, " ")
            list = ""
            for (i = 2; i <= n; i++) list = list ",\n         " f[i]
            managed[f[1]] = list
          }
        }
        {
          where = index($0, "@DEPENDS@:")
          if (where == 0) { print; next }
          printf "%s%s\n", substr($0, 1, where - 1), managed[substr($0, where + length("@DEPENDS@:"))]
        }
      ' "$source/debian/control" > "$source/debian/control.managed"
      mv "$source/debian/control.managed" "$source/debian/control"

      echo "deb: $(grep -c '^Package: ' "$source/debian/control") packages"
      ;;
    brew)
      tap=${BREW_TAP:?packaging.sh: name the BREW_TAP the formulae depend on each other through}
      url=${BREW_URL:?packaging.sh: name the BREW_URL the brew tarball is fetched from}
      sha256=${BREW_SHA256:?packaging.sh: name the BREW_SHA256 of that tarball}

      rm -rf "$source/Formula"
      mkdir "$source/Formula"

      find "$source/components" "$source/tools" -type f -name '*.rb.in' | sort | while read -r said_by_the_tool; do
        package=$(basename "$said_by_the_tool" .rb.in)
        managed=$({ stated_by_the_tool "$package"; needed_by "$package"; } | sort -u | sed "s|.*|  depends_on \"$tap/&\"|")
        export managed
        awk -v url="$url" -v sha256="$sha256" '
          $0 == "@DEPENDS@" { print ENVIRON["managed"]; next }
          { gsub(/@URL@/, url); gsub(/@SHA256@/, sha256); print }
        ' "$said_by_the_tool" | cat -s > "$source/Formula/$package.rb"
      done

      for schema in "$source"/contracts/*.schema.json; do
        package="gettoken-contract-$(basename "$schema" .schema.json)"
        {
          printf 'class %s < Formula\n' "$(class_name "$package")"
          printf '  desc "Token broker for AI agents - %s"\n' "$package"
          printf '  homepage "https://github.com/thruput-io/gettoken"\n'
          printf '  url "%s"\n' "$url"
          printf '  sha256 "%s"\n' "$sha256"
          printf '  license "Apache-2.0"\n\n'
          needed_by "$package" | sed "s|.*|  depends_on \"$tap/&\"|"
          printf '\n  def install\n'
          printf '    (share/"gettoken/contracts").install "contracts/%s"\n' "$(basename "$schema")"
          printf '  end\n\n'
          printf '  test do\n'
          printf '    assert_predicate share/"gettoken/contracts/%s", :exist?\n' "$(basename "$schema")"
          printf '  end\nend\n'
        } | cat -s > "$source/Formula/$package.rb"
      done

      echo "brew: $(find "$source/Formula" -name '*.rb' | wc -l | tr -d ' ') formulae"
      ;;
    *)
      echo "packaging.sh: no packaging for format '$fmt'" >&2
      exit 1
      ;;
  esac
done
