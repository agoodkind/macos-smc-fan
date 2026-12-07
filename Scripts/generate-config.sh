#!/bin/bash
# Generate Config.generated.swift and plist files from xcconfig build settings.
# Xcode exports xcconfig variables into its build phase environment.
set -euo pipefail

GENERATED_DIR="${DERIVED_FILE_DIR}/Generated"
TEMPLATES_DIR="${SRCROOT}/Templates"

mkdir -p "${GENERATED_DIR}"

GIT_COMMIT=$(git -C "${SRCROOT}" rev-parse --short HEAD 2>/dev/null || echo "unknown")
GIT_VERSION=$(git -C "${SRCROOT}" describe --tags --always --dirty 2>/dev/null || echo "dev")
GIT_DIRTY=$(git -C "${SRCROOT}" diff --quiet 2>/dev/null && echo "false" || echo "true")

# Write generated files directly into Generated/ without their template subdirectories.
find "${TEMPLATES_DIR}" -name '*.template' | while read -r template; do
  filename=$(basename "${template}" .template)
  sed \
    -e "s|@@HELPER_BUNDLE_ID@@|${HELPER_BUNDLE_ID}|g" \
    -e "s|@@APP_BUNDLE_ID@@|${APP_BUNDLE_ID}|g" \
    -e "s|@@DEVELOPMENT_TEAM@@|${DEVELOPMENT_TEAM}|g" \
    -e "s|@@BUNDLE_ID_PREFIX@@|${BUNDLE_ID_PREFIX}|g" \
    -e "s|@@MARKETING_VERSION@@|${MARKETING_VERSION}|g" \
    -e "s|@@CURRENT_PROJECT_VERSION@@|${CURRENT_PROJECT_VERSION}|g" \
    -e "s|@@GIT_COMMIT@@|${GIT_COMMIT}|g" \
    -e "s|@@GIT_VERSION@@|${GIT_VERSION}|g" \
    -e "s|@@GIT_DIRTY@@|${GIT_DIRTY}|g" \
    "${template}" > "${GENERATED_DIR}/${filename}"
done
