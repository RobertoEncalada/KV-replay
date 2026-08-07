param(
    [int]$Count = 250,
    [int]$BatchSize = 250,
    [int]$DelayMs = 0,
    [int]$TimeoutMs = 10000,
    [int]$HoldSeconds = 10,
    [string]$OutputDirectory = "."
)

$ErrorActionPreference = "Continue"

New-Item `
    -ItemType Directory `
    -Force `
    -Path $OutputDirectory `
    | Out-Null

$failureFile = Join-Path $OutputDirectory "failures.csv"
$summaryFile = Join-Path $OutputDirectory "summary.txt"

"connection,error" |
    Set-Content `
        -Path $failureFile `
        -Encoding UTF8

$records = New-Object System.Collections.Generic.List[object]

$startedAt = Get-Date

for ($start = 0; $start -lt $Count; $start += $BatchSize) {
    $end = [Math]::Min($start + $BatchSize, $Count)

    for ($index = $start; $index -lt $end; $index++) {
        $client = New-Object System.Net.Sockets.TcpClient

        $task = $client.ConnectAsync(
            "127.0.0.1",
            6379
        )

        $records.Add(
            [PSCustomObject]@{
                Id = $index + 1
                Client = $client
                Task = $task
            }
        )
    }

    if ($end -lt $Count -and $DelayMs -gt 0) {
        Start-Sleep -Milliseconds $DelayMs
    }
}

$successful = 0
$failed = 0
$connectedClients = New-Object System.Collections.Generic.List[object]

$payloadText = "*1`r`n`$4`r`nPING`r`n"
$payload = [System.Text.Encoding]::ASCII.GetBytes($payloadText)

foreach ($record in $records) {
    try {
        $completed = $record.Task.Wait($TimeoutMs)

        if (-not $completed) {
            throw "Timeout al conectar"
        }

        if (-not $record.Client.Connected) {
            throw "La conexión no quedó establecida"
        }

        $stream = $record.Client.GetStream()
        $stream.ReadTimeout = $TimeoutMs
        $stream.WriteTimeout = $TimeoutMs

        $stream.Write(
            $payload,
            0,
            $payload.Length
        )

        $buffer = New-Object byte[] 32

        $bytesRead = $stream.Read(
            $buffer,
            0,
            $buffer.Length
        )

        $reply = [System.Text.Encoding]::ASCII.GetString(
            $buffer,
            0,
            $bytesRead
        )

        if (-not $reply.StartsWith("+PONG")) {
            throw "Respuesta inesperada: $reply"
        }

        $successful++
        $connectedClients.Add($record.Client)
    }
    catch {
        $failed++

        $message = $_.Exception.GetBaseException().Message
        "$($record.Id),`"$message`"" |
            Add-Content `
                -Path $failureFile `
                -Encoding UTF8

        try {
            $record.Client.Close()
        }
        catch {
        }
    }
}

$connectionFinishedAt = Get-Date
$connectionDuration = (
    $connectionFinishedAt - $startedAt
).TotalMilliseconds

@(
    "requested_connections=$Count"
    "batch_size=$BatchSize"
    "delay_ms=$DelayMs"
    "successful_connections=$successful"
    "failed_connections=$failed"
    "connection_phase_ms=$([Math]::Round($connectionDuration, 2))"
    "hold_seconds=$HoldSeconds"
) |
    Set-Content `
        -Path $summaryFile `
        -Encoding UTF8

Write-Host "Conexiones solicitadas: $Count"
Write-Host "Conexiones exitosas:    $successful"
Write-Host "Conexiones fallidas:    $failed"
Write-Host "Manteniendo conexiones por $HoldSeconds segundos..."

Start-Sleep -Seconds $HoldSeconds

foreach ($client in $connectedClients) {
    try {
        $client.Close()
    }
    catch {
    }
}

Write-Host "Prueba terminada."
Write-Host "Resumen: $summaryFile"
