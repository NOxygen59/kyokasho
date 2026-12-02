#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
# Preuve du nom **effectif** du module de l'app, en Debug et en Release (diagnostics E4 A4, décision A de NOxygen59
# du 02/12/2026, constat 3 du passage 4 de Codex).
#
# Pourquoi : `DiagnosticCause.safeDomain` ne rend en clair que les types des modules de `approvedModules`, qui contient
# `Kyokasho`. Si le module de l'app changeait de nom, l'échec de préparation des pages à l'export s'écrirait `autre`.
# Une lecture du texte de `project.yml` et des `.xcconfig` ne suit ni les inclusions, ni les chemins entre guillemets,
# ni un réglage propre à Release : on demande donc à Xcode la valeur qu'il appliquera réellement.
#
# À lancer depuis la racine du dépôt, après `xcodegen generate`. Sort en erreur si, pour une configuration, xcodebuild
# échoue, ou si `PRODUCT_MODULE_NAME` n'apparaît pas exactement une fois avec la valeur `Kyokasho`.
set -u
ATTENDU="Kyokasho"
CODE=0
for CONFIG in Debug Release; do
  if ! SORTIE="$(xcodebuild -project Kyokasho.xcodeproj -target Kyokasho -configuration "$CONFIG" -showBuildSettings 2>&1)"; then
    printf '%s : xcodebuild -showBuildSettings en échec\n%s\n' "$CONFIG" "$SORTIE"
    CODE=1
    continue
  fi
  VALEURS="$(printf '%s\n' "$SORTIE" | sed -nE 's/^[[:space:]]+PRODUCT_MODULE_NAME = (.*)$/\1/p')"
  NOMBRE="$(printf '%s' "$VALEURS" | grep -c '' || true)"
  if [ "$NOMBRE" -ne 1 ] || [ "$VALEURS" != "$ATTENDU" ]; then
    printf '%s : PRODUCT_MODULE_NAME attendu « %s » une fois, obtenu %s ligne(s) : «%s»\n' "$CONFIG" "$ATTENDU" "$NOMBRE" "$VALEURS"
    CODE=1
  else
    printf '%s : PRODUCT_MODULE_NAME = %s\n' "$CONFIG" "$VALEURS"
  fi
done
exit "$CODE"
