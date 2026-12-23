param([Parameter(Mandatory = $true)][string]$Root)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$warnings = [System.Collections.Generic.List[string]]::new()
$runs = @{}
$projects = @{}

Get-ChildItem -LiteralPath $Root -File -Recurse -ErrorAction Stop |
    Where-Object { $_.Extension -in '.csproj', '.fsproj', '.vbproj' } |
    ForEach-Object {
        $key = $_.BaseName.ToLowerInvariant()
        if (-not $projects.ContainsKey($key)) { $projects[$key] = @() }
        $projects[$key] += $_.FullName
    }

foreach ($file in (Get-ChildItem -LiteralPath $Root -Filter '*.trx' -File -Recurse -ErrorAction Stop)) {
    try {
        $xml = [xml][System.IO.File]::ReadAllText($file.FullName)
        $testRun = $xml.SelectSingleNode("/*[local-name()='TestRun']")
        if (-not $testRun) { throw 'Not a TRX TestRun document.' }

        $project = $null
        $assemblies = @($xml.SelectNodes("//*[local-name()='TestMethod']/@codeBase") |
            ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.Value).ToLowerInvariant() } |
            Sort-Object -Unique)
        $matches = @($assemblies | ForEach-Object { if ($projects.ContainsKey($_)) { $projects[$_] } } |
            Sort-Object -Unique)
        if ($matches.Count -eq 1) {
            $project = $matches[0]
        } else {
            $directory = $file.Directory
            while ($directory -and $directory.FullName.Length -ge $Root.Length) {
                $localProjects = @(Get-ChildItem -LiteralPath $directory.FullName -File |
                    Where-Object { $_.Extension -in '.csproj', '.fsproj', '.vbproj' })
                if ($localProjects.Count -eq 1) {
                    $project = $localProjects[0].FullName
                    break
                }
                $directory = $directory.Parent
            }
        }
        if (-not $project) {
            $project = $file.FullName
            $warnings.Add("Could not identify the project for $($file.FullName); showing this file separately.")
        }

        if ($runs.ContainsKey($project) -and $runs[$project].modified -ge $file.LastWriteTimeUtc) {
            continue
        }
        $deployment = $testRun.SelectSingleNode("./*[local-name()='TestSettings']/*[local-name()='Deployment']")
        $tests = @($xml.SelectNodes("//*[local-name()='UnitTestResult']") | ForEach-Object {
            $message = $_.SelectSingleNode("./*[local-name()='Output']/*[local-name()='ErrorInfo']/*[local-name()='Message']")
            $stack = $_.SelectSingleNode("./*[local-name()='Output']/*[local-name()='ErrorInfo']/*[local-name()='StackTrace']")
            $relativeDirectory = $_.GetAttribute('relativeResultsDirectory')
            $attachmentNodes = $_.SelectNodes("./*[local-name()='ResultFiles']/*[local-name()='ResultFile']/@path | ./*[local-name()='Output']/*[local-name()='ResultFiles']/*[local-name()='ResultFile']/@path | ./*[local-name()='CollectorDataEntries']/*[local-name()='Collector']/*[local-name()='UriAttachments']/*[local-name()='UriAttachment']/*[local-name()='A']/@href")
            $attachments = @($attachmentNodes | ForEach-Object {
                $path = $_.Value
                if ([string]::IsNullOrWhiteSpace($path)) { return }
                if ($deployment -and $deployment.GetAttribute('runDeploymentRoot') -and $relativeDirectory -and
                    -not [System.IO.Path]::IsPathRooted($path) -and $path -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
                    try {
                        $base = Join-Path $file.DirectoryName $deployment.GetAttribute('runDeploymentRoot')
                        $base = Join-Path (Join-Path $base 'In') $relativeDirectory
                        $path = Join-Path $base $path
                    } catch {
                        # Keep the original path if the TRX was produced on another machine.
                    }
                }
                $path
            })
            @{
                name = [string]$_.GetAttribute('testName')
                outcome = [string]$_.GetAttribute('outcome')
                duration = [string]$_.GetAttribute('duration')
                message = if ($message) { $message.InnerText } else { '' }
                stack = if ($stack) { $stack.InnerText } else { '' }
                attachments = $attachments
            }
        })
        $summary = $xml.SelectSingleNode("//*[local-name()='ResultSummary']")
        $times = $testRun.SelectSingleNode("./*[local-name()='Times']")
        $durationSeconds = $null
        if ($times) {
            $start = [DateTimeOffset]::MinValue
            $finish = [DateTimeOffset]::MinValue
            $culture = [System.Globalization.CultureInfo]::InvariantCulture
            $style = [System.Globalization.DateTimeStyles]::None
            if ([DateTimeOffset]::TryParse($times.GetAttribute('start'), $culture, $style, [ref]$start) -and
                [DateTimeOffset]::TryParse($times.GetAttribute('finish'), $culture, $style, [ref]$finish) -and
                $finish -ge $start) {
                $durationSeconds = ($finish - $start).TotalSeconds
            }
        }
        $runs[$project] = @{
            modified = $file.LastWriteTimeUtc
            project = $project
            path = $file.FullName
            outcome = if ($summary) { $summary.GetAttribute('outcome') } else { 'Unknown' }
            tests = $tests
            duration_seconds = $durationSeconds
        }
    } catch {
        $warnings.Add("Could not read $($file.FullName): $($_.Exception.Message)")
    }
}

$result = @{
    runs = @($runs.Values | Sort-Object project | ForEach-Object {
        @{ project = $_.project; path = $_.path; outcome = $_.outcome; tests = $_.tests; duration_seconds = $_.duration_seconds }
    })
    warnings = @($warnings.ToArray())
}
ConvertTo-Json -InputObject $result -Depth 10 -Compress
