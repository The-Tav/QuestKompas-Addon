#!/usr/bin/env bash
# Uploads QuestKompas.zip, the same file as in the GitHub release, to CurseForge.
# Does nothing until the TOC has an X-Curse-Project-ID line and the repository has a CF_API_TOKEN secret.
#
# Usage: curseforge.sh <version>
set -euo pipefail

version=$1
site=${CF_SITE:-https://wow.curseforge.com}
toc=QuestKompas/QuestKompas.toc
forever=88568 # CurseForge's id for the game versions of World of Warcraft: Forever

field() { sed -n "s/^## $1: *//p" "$toc" | tr -d '\r'; }

project=$(field X-Curse-Project-ID)
if [[ -z $project || -z ${CF_API_TOKEN:-} ]]; then
  echo "::notice::Not uploaded to CurseForge: the project id or the CF_API_TOKEN secret is missing"
  exit 0
fi

interface=$(field Interface)
game="$((interface / 10000)).$((interface / 100 % 100)).$((interface % 100))"
versions=$(curl -fsS --retry 3 -H "X-Api-Token: $CF_API_TOKEN" "$site/api/game/wow/versions")
id=$(jq -r --arg name "$game" --argjson type "$forever" \
  'map(select(.gameVersionTypeID == $type and .name == $name))[0].id // empty' <<<"$versions")
if [[ -z $id ]]; then
  known=$(jq -r --argjson type "$forever" 'map(select(.gameVersionTypeID == $type).name) | join(", ")' <<<"$versions")
  echo "::error::CurseForge does not know Forever $game, only: $known"
  exit 1
fi

metadata=$(jq -n --arg name "$version" --argjson game "$id" --rawfile changelog "release-notes/$version.md" '{
  displayName: $name,
  gameVersions: [$game],
  releaseType: "release",
  changelog: $changelog,
  changelogType: "markdown",
  relations: {projects: [
    {slug: "questiedb", type: "requiredDependency"},
    {slug: "questie", type: "optionalDependency"},
    {slug: "shortest-path-forever", type: "optionalDependency"}
  ]}
}')
answer=$(mktemp)
status=$(curl -sS -o "$answer" -w '%{http_code}' -H "X-Api-Token: $CF_API_TOKEN" \
  -F "metadata=<-" -F "file=@QuestKompas.zip" "$site/api/projects/$project/upload-file" <<<"$metadata")
if [[ $status != 200 ]]; then
  echo "::error::CurseForge answered $status: $(head -c 500 "$answer")"
  exit 1
fi
echo "Uploaded $version for Forever $game to CurseForge project $project"
