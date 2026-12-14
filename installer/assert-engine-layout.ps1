# The same check runs before WiX harvesting and against the installed files.
# Both .NET variants need their own deps.json and assets beside the engine.
function Assert-RstEngineLayout([string]$AppRoot, [string]$Year) {
  $updated = Join-Path $AppRoot 'net10'
  $variants = [ordered]@{}
  if ($Year -in '2025', '2026') {
    $variants[$AppRoot] = 8
    $variants[$updated] = 10
  } elseif ($Year -eq '2027') {
    $variants[$AppRoot] = 10
    if (Test-Path -LiteralPath $updated) { throw "Unexpected second engine in $updated" }
  } else {
    throw "Unsupported Revit year $Year"
  }

  foreach ($dir in $variants.Keys) {
    foreach ($file in 'RST.Engine.dll', 'RST.UI.dll', 'RST.Core.dll', 'Assets\branding.png', 'Assets\lookup\addin_lookup.json') {
      $path = Join-Path $dir $file
      if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing $path" }
    }
    $deps = Get-Content -LiteralPath (Join-Path $dir 'RST.Engine.deps.json') -Raw | ConvertFrom-Json
    $expected = ".NETCoreApp,Version=v$($variants[$dir]).0"
    if ($deps.runtimeTarget.name -ne $expected) {
      throw "Expected $expected in $dir, got $($deps.runtimeTarget.name)"
    }
  }
}
