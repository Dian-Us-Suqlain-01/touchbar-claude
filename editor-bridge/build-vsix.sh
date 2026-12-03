#!/bin/sh
# Packages the bridge as build/touchbarclaude-bridge.vsix (a vsix is a zip; no vsce needed).
set -e
cd "$(dirname "$0")"
OUT="../build/touchbarclaude-bridge.vsix"
STAGE="../build/bridge-stage"; rm -rf "$STAGE"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/extension" ../build
cp package.json extension.js "$STAGE/extension/"
cat > "$STAGE/extension.vsixmanifest" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011">
  <Metadata>
    <Identity Language="en-US" Id="bridge" Version="0.0.2" Publisher="touchbarclaude"/>
    <DisplayName>Touchbar Claude Bridge</DisplayName>
    <Description xml:space="preserve">Lets Touchbar Claude bring a Claude session's terminal tab forward.</Description>
    <Properties><Property Id="Microsoft.VisualStudio.Code.Engine" Value="^1.74.0"/></Properties>
  </Metadata>
  <Installation><InstallationTarget Id="Microsoft.VisualStudio.Code"/></Installation>
  <Dependencies/>
  <Assets><Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true"/></Assets>
</PackageManifest>
XML
cat > "$STAGE/[Content_Types].xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension=".json" ContentType="application/json"/>
  <Default Extension=".js" ContentType="application/javascript"/>
  <Default Extension=".vsixmanifest" ContentType="text/xml"/>
</Types>
XML
rm -f "$OUT"
(cd "$STAGE" && zip -qr - .) > "$OUT"
echo "Built ${OUT#../}"
