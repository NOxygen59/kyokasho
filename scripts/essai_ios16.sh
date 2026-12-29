#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
#
# Passe les tests de KyokashoKit avec les textes rendus comme sous iOS 16 (voir essai_ios16/Rendu16.swift), dans une copie jetable.
# À lancer avant chaque candidate. `KYOKASHO_ATELIER` et `KYOKASHO_UNIDIC` (facultatifs) y ajoutent la lecture des vrais manuels.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COPY="$(mktemp -d)"
trap 'rm -rf "$COPY"' EXIT
cp -Rc "$ROOT/App" "$ROOT/Packages" "$ROOT/docs" "$ROOT/scripts" "$ROOT/tools" "$ROOT/project.yml" "$COPY/"
cd "$COPY/Packages/KyokashoKit"
find Sources Tests -name '*.swift' -exec perl -pi -e 's/\bURL\(string:\s*/adresse16(/g; s/\bURLComponents\(string:\s*/parties16(/g' {} +
for target in Sources/*/ Tests/*/; do
  if ls "$target"*.swift >/dev/null 2>&1; then cp "$ROOT/scripts/essai_ios16/Rendu16.swift" "$target"; fi
done
# StyleTokensGuardTests lit les chemins du dépôt, pas les textes : la copie le tromperait.
swift test --disable-automatic-resolution --skip StyleTokensGuardTests
echo "ESSAI IOS 16 : OK"
