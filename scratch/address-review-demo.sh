#!/usr/bin/env bash
# Throwaway file for testing /team-os:address-review (#24). Do not merge.
set -u

greet() {
  local name=$1
  echo "Hello, $name"
}

greet "${1:-world}"
