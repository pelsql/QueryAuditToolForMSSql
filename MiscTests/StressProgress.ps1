# Ce fichier est chargé par le lanceur et par chaque client avec le point de
# dot sourcing. Ils partagent les définitions, mais chacun a ses propres variables.
# Seuls les objets Windows nommés ci-dessous traversent la frontière des processus.

function Open-StressChannel {
    param([string]$Name, [int]$ClientCount)

    # Un nom unique par essai. Local\ limite la visibilité à la session Windows.
    # Le lanceur crée les objets. Les clients ouvrent les mêmes objets par leur nom.
    $map = $view = $gate = $mutex = $null
    try {
        if ($ClientCount -gt 0) {
            $map = [IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew($Name, 1088L * $ClientCount)
            # ManualReset réveille tous les clients et reste signalé. Un client prêt
            # qui entre dans WaitOne juste après Set reçoit donc aussi le départ.
            $gate = [Threading.EventWaitHandle]::new($false, 'ManualReset', "$Name-Start")
            $mutex = [Threading.Mutex]::new($false, "$Name-Lock")
        } else {
            $map = [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting($Name)
            $gate = [Threading.EventWaitHandle]::OpenExisting("$Name-Start")
            $mutex = [Threading.Mutex]::OpenExisting("$Name-Lock")
        }
        $view = $map.CreateViewAccessor()
        [pscustomobject]@{ Map=$map; View=$view; Gate=$gate; Mutex=$mutex }
    } catch {
        foreach ($resource in @($view,$map,$gate,$mutex)) {
            if ($null -ne $resource) { $resource.Dispose() }
        }
        throw
    }
}

function Close-StressChannel($Channel) {
    # Chaque processus libère ses propres poignées. Windows récupère la mémoire
    # lorsque le dernier processus ferme sa vue et sa poignée.
    $Channel.View.Dispose()
    $Channel.Map.Dispose()
    $Channel.Gate.Dispose()
    $Channel.Mutex.Dispose()
}

function Enter-StressLock($Channel) {
    # Le verrou protège seulement la copie des compteurs. Aucune attente SQL,
    # écriture console ou temporisation ne doit se faire sous ce verrou.
    try {
        if (!$Channel.Mutex.WaitOne(5000)) { throw 'Délai dépassé sur le verrou de progression.' }
    } catch [Threading.AbandonedMutexException] {
        # Windows nous a déjà transmis le verrou du processus interrompu.
        # Le lanceur vérifie séparément le code de sortie de chaque processus.
    }
}

function Write-StressProgress {
    param($Channel, [int]$Client, [int]$State, [int]$Planned, [int]$Done,
          [int]$Rows, [int]$Spid, [int]$Changes, [long]$ElapsedMs, [string]$Message)
    if (!$Channel) { return } # Le client peut aussi être exécuté seul.
    # Chaque client dispose de 64 octets pour les compteurs et de 1024 octets
    # pour le diagnostic UTF-16. Sa longueur en octets est stockée à la position 40.
    $base = 1088L * ($Client - 1)
    $values = [int[]]@($PID,$State,$Planned,$Done,$Rows,$Spid,$Changes,([int]($State -eq 4)))
    Enter-StressLock $Channel
    try {
        $Channel.View.WriteArray($base, $values, 0, $values.Length)
        $Channel.View.Write($base + 32, $ElapsedMs)
        if ($Message) {
            $bytes = [Text.Encoding]::Unicode.GetBytes($Message.Substring(0,[Math]::Min(512,$Message.Length)))
            $Channel.View.WriteArray($base + 64, $bytes, 0, $bytes.Length)
            $Channel.View.Write($base + 40, [int]$bytes.Length)
        }
    } finally { $Channel.Mutex.ReleaseMutex() }
}

function Read-StressProgress($Channel, [int]$Client) {
    $base = 1088L * ($Client - 1)
    $message = ''
    $values = [int[]]::new(8)
    Enter-StressLock $Channel
    try {
        $null = $Channel.View.ReadArray($base, $values, 0, $values.Length)
        $ms = $Channel.View.ReadInt64($base + 32)
        if ($values[7]) {
            $length = $Channel.View.ReadInt32($base + 40)
            if ($length -gt 0 -and $length -le 1024) {
                $bytes = [byte[]]::new($length)
                $null = $Channel.View.ReadArray($base + 64, $bytes, 0, $length)
                $message = [Text.Encoding]::Unicode.GetString($bytes)
            }
        }
    } finally { $Channel.Mutex.ReleaseMutex() }
    # Les zones neuves sont remplies de zéros. L’état 0 couvre donc aussi le
    # démarrage de powershell.exe avant la première publication du client.
    [pscustomobject]@{
        Client=$Client; PID=$values[0]; State=$values[1]; Planned=$values[2]
        Done=$values[3]; Rows=$values[4]; Spid=$values[5]; Changes=$values[6]
        Errors=$values[7]; ElapsedMs=$ms; Message=$message
    }
}
