$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Get-LineNumber {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Text,
        [Parameter(Mandatory)][int] $Index,
        [int] $LineOffset = 0
    )
    @($Text.Substring(0, [Math]::Min($Index, $Text.Length)).Split("`n")).Count + $LineOffset
}

function Get-LineEnd {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Text,
        [Parameter(Mandatory)][int] $Index
    )
    $end = $Text.IndexOf("`n", $Index)
    if ($end -lt 0) {
        return $Text.Length
    }
    $end
}

function Get-TomlStringEnd {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string] $Text,
        [Parameter(Mandatory)][int] $Start,
        [int] $LineOffset = 0
    )
    $quote = $Text[$Start]
    $isBasic = $quote -ceq '"'
    $triple = [string]::new($quote, 3)
    if ($Text.Length -ge $Start + 3 -and $Text.Substring($Start, 3) -ceq $triple) {
        $index = $Start + 3
        while ($index -lt $Text.Length) {
            if ($isBasic -and $Text[$index] -ceq '\') {
                $index += 2
                continue
            }
            if ($Text.Length -ge $index + 3 -and $Text.Substring($index, 3) -ceq $triple) {
                $index += 3
                $extra = 0
                while ($extra -lt 2 -and $index -lt $Text.Length -and $Text[$index] -ceq $quote) {
                    $index++
                    $extra++
                }
                return $index
            }
            $index++
        }
        $line = Get-LineNumber -Text $Text -Index $Start -LineOffset $LineOffset
        throw [System.FormatException]::new("line ${line}: the multi-line string is never closed.")
    }
    $index = $Start + 1
    while ($index -lt $Text.Length -and $Text[$index] -cne "`n") {
        if ($isBasic -and $Text[$index] -ceq '\') {
            $index += 2
            continue
        }
        if ($Text[$index] -ceq $quote) {
            return $index + 1
        }
        $index++
    }
    $line = Get-LineNumber -Text $Text -Index $Start -LineOffset $LineOffset
    throw [System.FormatException]::new("line ${line}: the string isn't closed on the same line.")
}

function ConvertFrom-TomlKey {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string] $Key
    )
    $parts = [System.Collections.Generic.List[string]]::new()
    $index = 0
    while ($index -lt $Key.Length) {
        while ($index -lt $Key.Length -and $Key[$index] -cin ' ', "`t") {
            $index++
        }
        if ($index -ge $Key.Length) {
            break
        }
        if ($Key[$index] -cin "'", '"') {
            $end = Get-TomlStringEnd -Text $Key -Start $index
            $parts.Add((ConvertFrom-TomlString -Token $Key.Substring($index, $end - $index)))
            $index = $end
            while ($index -lt $Key.Length -and $Key[$index] -cin ' ', "`t") {
                $index++
            }
            if ($index -lt $Key.Length -and $Key[$index] -ceq '.') {
                $index++
            } elseif ($index -lt $Key.Length) {
                throw [System.FormatException]::new("Invalid TOML key: $Key")
            }
        } else {
            $dot = $Key.IndexOf('.', $index)
            if ($dot -lt 0) {
                $parts.Add($Key.Substring($index).Trim())
                break
            }
            $parts.Add($Key.Substring($index, $dot - $index).Trim())
            $index = $dot + 1
        }
    }
    $parts -join '.'
}

function Read-TomlEntry {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Text,
        [int] $LineOffset = 0
    )
    $index = 0
    while ($index -lt $Text.Length) {
        $char = $Text[$index]
        if ($char -cin ' ', "`t", "`r", "`n") {
            $index++
            continue
        }
        if ($char -ceq '#') {
            $index = Get-LineEnd -Text $Text -Index $index
            continue
        }
        $keyStart = $index
        while ($index -lt $Text.Length -and $Text[$index] -cne '=' -and $Text[$index] -cne "`n") {
            if ($Text[$index] -cin "'", '"') {
                $index = Get-TomlStringEnd -Text $Text -Start $index -LineOffset $LineOffset
            } else {
                $index++
            }
        }
        if ($index -ge $Text.Length -or $Text[$index] -ceq "`n") {
            $line = Get-LineNumber -Text $Text -Index $keyStart -LineOffset $LineOffset
            throw [System.FormatException]::new("line ${line}: expected key = value.")
        }
        $rawKey = $Text.Substring($keyStart, $index - $keyStart).Trim()
        $key = ConvertFrom-TomlKey -Key $rawKey
        $index++
        while ($index -lt $Text.Length -and $Text[$index] -cin ' ', "`t") {
            $index++
        }
        $valueStart = $index
        $valueEnd = $index
        $depth = 0
        while ($index -lt $Text.Length) {
            $char = $Text[$index]
            if ($char -cin "'", '"') {
                $index = Get-TomlStringEnd -Text $Text -Start $index -LineOffset $LineOffset
                $valueEnd = $index
                continue
            }
            if ($char -ceq '#') {
                $index = Get-LineEnd -Text $Text -Index $index
                continue
            }
            if ($char -ceq "`n" -and $depth -eq 0) {
                break
            }
            if ($char -cin '[', '{') {
                $depth++
            } elseif ($char -cin ']', '}') {
                $depth--
            }
            $index++
            if ($char -cnotin ' ', "`t", "`r", "`n") {
                $valueEnd = $index
            }
        }
        if ($depth -ne 0) {
            $line = Get-LineNumber -Text $Text -Index $valueStart -LineOffset $LineOffset
            throw [System.FormatException]::new("line ${line}: the value of $key is never closed.")
        }
        if ($valueEnd -eq $valueStart) {
            $line = Get-LineNumber -Text $Text -Index $keyStart -LineOffset $LineOffset
            throw [System.FormatException]::new("line ${line}: $key has no value.")
        }
        [pscustomobject]@{
            Key        = $key
            RawKey     = $rawKey
            Value      = $Text.Substring($valueStart, $valueEnd - $valueStart)
            ValueStart = $valueStart
            ValueEnd   = $valueEnd
        }
    }
}

function Read-TomlStringArray {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string] $Key,
        [Parameter(Mandatory)][string] $Value,
        [int] $LineOffset = 0
    )
    if (-not $Value.StartsWith('[')) {
        throw [System.FormatException]::new("$Key has to be an array of strings.")
    }
    $index = 1
    while ($index -lt $Value.Length) {
        $char = $Value[$index]
        if ($char -ceq ']') {
            return
        }
        if ($char -cin "'", '"') {
            $end = Get-TomlStringEnd -Text $Value -Start $index -LineOffset $LineOffset
            $Value.Substring($index, $end - $index)
            $index = $end
        } elseif ($char -ceq '#') {
            $index = Get-LineEnd -Text $Value -Index $index
        } elseif ($char -cin ' ', "`t", "`r", "`n", ',') {
            $index++
        } else {
            throw [System.FormatException]::new("$Key has to be an array of strings.")
        }
    }
    throw [System.FormatException]::new("$Key has to be an array of strings.")
}

function ConvertFrom-TomlString {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string] $Token
    )
    $quote = $Token.Substring(0, 1)
    $width = if ($Token.StartsWith($quote * 3) -and $Token.Length -ge 6) { 3 } else { 1 }
    $inner = $Token.Substring($width, $Token.Length - 2 * $width)
    if ($width -eq 3 -and $inner.StartsWith("`n")) {
        $inner = $inner.Substring(1)
    }
    if ($quote -ceq "'") {
        return $inner
    }
    $escapes = @{ 'b' = "`b"; 't' = "`t"; 'n' = "`n"; 'f' = "`f"; 'r' = "`r"; '"' = '"'; '\' = '\' }
    $decode = [System.Text.RegularExpressions.MatchEvaluator] {
        param([System.Text.RegularExpressions.Match] $found)
        if ($found.Groups['hex'].Success) {
            return [char]::ConvertFromUtf32([Convert]::ToInt32($found.Groups['hex'].Value, 16))
        }
        $name = $found.Groups['char'].Value
        if ($escapes.ContainsKey($name)) {
            return $escapes[$name]
        }
        $found.Value
    }
    [regex]::Replace($inner, '\\(?:u(?<hex>[0-9A-Fa-f]{4})|U(?<hex>[0-9A-Fa-f]{8})|(?<char>[\s\S]))', $decode)
}

function Get-TomlSection {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Text
    )
    $pattern = '(?m)^[ \t]*(?<name>\[\[[^\[\]\n]+\]\]|\[[^\[\]\n]+\])[ \t]*(?:#[^\n]*)?$'
    $name = ''
    $start = 0
    $bodyStart = 0
    foreach ($header in [regex]::Matches($Text, $pattern)) {
        [pscustomobject]@{ Name = $name; Start = $start; BodyStart = $bodyStart; End = $header.Index }
        $name = $header.Groups['name'].Value
        $start = $header.Index
        $bodyStart = $header.Index + $header.Length
    }
    [pscustomobject]@{ Name = $name; Start = $start; BodyStart = $bodyStart; End = $Text.Length }
}

function Merge-TomlTable {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string] $Text,
        [Parameter(Mandatory)][pscustomobject] $Section,
        [Parameter(Mandatory)][AllowEmptyString()][string] $Body,
        [string[]] $ListKey = @(),
        [int] $AdditionLineOffset = 0
    )
    $baseBody = $Text.Substring($Section.BodyStart, $Section.End - $Section.BodyStart)
    $baseLineOffset = (Get-LineNumber -Text $Text -Index $Section.BodyStart) - 1
    $baseEntries = @(Read-TomlEntry -Text $baseBody -LineOffset $baseLineOffset)
    $collisions = [System.Collections.Generic.List[string]]::new()
    $added = [System.Collections.Generic.List[string]]::new()
    $extraItems = @{}
    foreach ($entry in @(Read-TomlEntry -Text $Body -LineOffset $AdditionLineOffset)) {
        $existing = @($baseEntries | Where-Object { $_.Key -ceq $entry.Key })
        if ($existing.Count -eq 0) {
            $added.Add("$($entry.RawKey) = $($entry.Value)")
        } elseif ($entry.Key -cin $ListKey) {
            if (-not $extraItems.ContainsKey($entry.Key)) {
                $extraItems[$entry.Key] = [System.Collections.Generic.List[string]]::new()
            }
            $entryOffset = $AdditionLineOffset + (Get-LineNumber -Text $Body -Index $entry.ValueStart) - 1
            $parsed = @(Read-TomlStringArray -Key $entry.Key -Value $entry.Value -LineOffset $entryOffset)
            $extraItems[$entry.Key].AddRange([string[]]$parsed)
        } else {
            $collisions.Add("$($entry.Key) in $($Section.Name)")
        }
    }
    $newBody = $baseBody
    foreach ($entry in @($baseEntries | Sort-Object -Property ValueStart -Descending)) {
        if (-not $extraItems.ContainsKey($entry.Key)) {
            continue
        }
        $baseEntryOffset = $baseLineOffset + (Get-LineNumber -Text $baseBody -Index $entry.ValueStart) - 1
        $items = @(Read-TomlStringArray -Key $entry.Key -Value $entry.Value -LineOffset $baseEntryOffset)
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($item in $items) {
            $null = $seen.Add((ConvertFrom-TomlString -Token $item))
        }
        $extra = @(foreach ($item in $extraItems[$entry.Key]) {
                if ($seen.Add((ConvertFrom-TomlString -Token $item))) {
                    $item
                }
            })
        if ($extra.Count -eq 0) {
            continue
        }
        $rows = @(foreach ($item in @($items; $extra)) { "  $item," })
        $array = "[`n" + ($rows -join "`n") + "`n]"
        $newBody = $newBody.Substring(0, $entry.ValueStart) + $array + $newBody.Substring($entry.ValueEnd)
    }
    if ($added.Count -gt 0) {
        $trimmed = $newBody.TrimEnd()
        $newBody = $trimmed + "`n" + ($added -join "`n") + $newBody.Substring($trimmed.Length)
    }
    [pscustomobject]@{
        Text       = $Text.Substring(0, $Section.BodyStart) + $newBody + $Text.Substring($Section.End)
        Collisions = $collisions.ToArray()
    }
}

function Merge-LocalToml {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string] $Text,
        [Parameter(Mandatory)][AllowEmptyString()][string] $Addition,
        [hashtable] $Mergeable = @{}
    )
    $tables = @(foreach ($section in Get-TomlSection -Text $Text) {
            if ($section.Name) {
                $section.Name
            }
        })
    $kept = [System.Text.StringBuilder]::new()
    $repeated = [System.Collections.Generic.List[string]]::new()
    $collisions = [System.Collections.Generic.List[string]]::new()
    foreach ($section in @(Get-TomlSection -Text $Addition)) {
        if (-not $section.Name) {
            $loose = @(Read-TomlEntry -Text $Addition.Substring(0, $section.End))
            if ($loose.Count -gt 0) {
                $line = Get-LineNumber -Text $Addition -Index $loose[0].ValueStart
                $hint = 'Put it under its table header, like [sources].'
                throw [System.FormatException]::new("line ${line}: $($loose[0].Key) comes before any table. $hint")
            }
        }
        if (-not $section.Name -or $section.Name -cnotin $tables) {
            $null = $kept.Append($Addition.Substring($section.Start, $section.End - $section.Start))
            continue
        }
        $mergeName = @($Mergeable.Keys | Where-Object { $_ -ceq $section.Name })
        if ($mergeName.Count -eq 0) {
            $repeated.Add($section.Name)
            continue
        }
        $lines = [System.Collections.Generic.List[string]]::new([string[]]$kept.ToString().Split("`n"))
        while ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -match '^\s*(#.*)?$') {
            $lines.RemoveAt($lines.Count - 1)
        }
        $null = $kept.Clear()
        if ($lines.Count -gt 0) {
            $null = $kept.Append(($lines -join "`n") + "`n`n")
        }
        $target = @(Get-TomlSection -Text $Text | Where-Object { $_.Name -ceq $section.Name })[0]
        $body = $Addition.Substring($section.BodyStart, $section.End - $section.BodyStart)
        $additionOffset = (Get-LineNumber -Text $Addition -Index $section.BodyStart) - 1
        $tableParams = @{
            Text               = $Text
            Section            = $target
            Body               = $body
            ListKey            = @($Mergeable[$mergeName[0]])
            AdditionLineOffset = $additionOffset
        }
        $merged = Merge-TomlTable @tableParams
        $Text = $merged.Text
        foreach ($collision in $merged.Collisions) {
            $collisions.Add($collision)
        }
    }
    $rest = $kept.ToString().Trim()
    if ($rest) {
        $Text = $Text.TrimEnd("`n") + "`n`n" + $rest + "`n"
    }
    [pscustomobject]@{
        Text       = $Text
        Repeated   = $repeated.ToArray()
        Collisions = $collisions.ToArray()
    }
}

Export-ModuleMember -Function Merge-LocalToml
