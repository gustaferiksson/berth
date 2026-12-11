#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

{
  echo "#if DEBUG"
  echo "extension Snapshot {"
  echo "    static let storeProperties: [(name: String, read: @MainActor @Sendable (Store) -> Void)] = ["
  awk '
    /^final class Store/ { inside = 1; next }
    inside && /^}/ { inside = 0 }
    inside && /^    @ObservationIgnored *$/ { skip = 1; next }
    inside && /^    @ObservationIgnored/ { next }
    inside && /^    (private\(set\) )?var [a-zA-Z]+/ {
      line = $0
      if (skip) { skip = 0; next }
      name = line
      sub(/^    (private\(set\) )?var /, "", name)
      sub(/[^a-zA-Z0-9].*$/, "", name)
      stored = line ~ / = / || line !~ /\{/
      if (!stored) { pending = name; next }
      print "        (\"" name "\", { _ = $0." name " }),"
      next
    }
    pending != "" { if ($0 ~ /^        (didSet|willSet)/) print "        (\"" pending "\", { _ = $0." pending " }),"; pending = "" }
    { skip = 0 }
  ' Sources/Store.swift
  echo "    ]"
  echo "}"
  echo "#endif"
} > Sources/SnapshotPerfProperties.swift
