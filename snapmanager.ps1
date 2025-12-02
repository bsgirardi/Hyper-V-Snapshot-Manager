# Script Hyper-V Snapshot Manager
# Autor: Bruno Girardi
# Descrição: Remove snapshots, aguarda merges e cria novos snapshots com medição de tempo detalhada

# Verificar se o módulo Hyper-V está disponível
if (-not (Get-Module -ListAvailable -Name Hyper-V)) {
    Write-Error "Módulo Hyper-V não encontrado. Execute este script em um host Hyper-V."
    exit 1
}

# Importar módulo Hyper-V
Import-Module Hyper-V -ErrorAction Stop

# Configurações
$CheckInterval = 30  # Intervalo entre verificações em segundos

# Estruturas para armazenamento de tempos
$Global:ExecutionTimes = @{
    TotalStart = $null
    TotalEnd = $null
    TotalDuration = $null
    VMs = @{}
    Steps = @{}
}

# Iniciar cronômetro total
$Global:ExecutionTimes.TotalStart = Get-Date
Write-Host "=== INÍCIO DA EXECUÇÃO: $($Global:ExecutionTimes.TotalStart.ToString('dd/MM/yyyy HH:mm:ss')) ===" -ForegroundColor Green

# Função para formatar tempo
function Format-TimeSpan {
    param([TimeSpan]$TimeSpan)
    
    if ($null -eq $TimeSpan) {
        return "00:00:00"
    }
    
    if ($TimeSpan.TotalHours -ge 1) {
        return "$([math]::Floor($TimeSpan.TotalHours))h $($TimeSpan.Minutes)m $($TimeSpan.Seconds)s"
    } elseif ($TimeSpan.TotalMinutes -ge 1) {
        return "$([math]::Floor($TimeSpan.TotalMinutes))m $($TimeSpan.Seconds)s"
    } else {
        return "$([math]::Round($TimeSpan.TotalSeconds, 2))s"
    }
}

# Função para registrar tempo de uma etapa
function Register-ExecutionTime {
    param(
        [string]$StepName,
        [string]$VMName = "",
        [DateTime]$StartTime,
        [DateTime]$EndTime
    )
    
    # Se StartTime ou EndTime forem nulos, usar o tempo atual como fallback
    if ($null -eq $StartTime) {
        $StartTime = Get-Date
    }
    
    if ($null -eq $EndTime) {
        $EndTime = Get-Date
    }
    
    $duration = $EndTime - $StartTime
    
    if ($VMName -ne "") {
        if (-not $Global:ExecutionTimes.VMs.ContainsKey($VMName)) {
            $Global:ExecutionTimes.VMs[$VMName] = @{
                MergeStart = $null
                MergeEnd = $null
                MergeDuration = $null
                SnapshotStart = $null
                SnapshotEnd = $null
                SnapshotDuration = $null
                TotalDuration = $null
            }
        }
        
        if ($StepName -eq "Merge") {
            $Global:ExecutionTimes.VMs[$VMName].MergeStart = $StartTime
            $Global:ExecutionTimes.VMs[$VMName].MergeEnd = $EndTime
            $Global:ExecutionTimes.VMs[$VMName].MergeDuration = $duration
        } elseif ($StepName -eq "Snapshot") {
            $Global:ExecutionTimes.VMs[$VMName].SnapshotStart = $StartTime
            $Global:ExecutionTimes.VMs[$VMName].SnapshotEnd = $EndTime
            $Global:ExecutionTimes.VMs[$VMName].SnapshotDuration = $duration
        }
        
        # Calcular tempo total da VM
        $Global:ExecutionTimes.VMs[$VMName].TotalDuration = New-TimeSpan
        if ($Global:ExecutionTimes.VMs[$VMName].MergeDuration) {
            $Global:ExecutionTimes.VMs[$VMName].TotalDuration += $Global:ExecutionTimes.VMs[$VMName].MergeDuration
        }
        if ($Global:ExecutionTimes.VMs[$VMName].SnapshotDuration) {
            $Global:ExecutionTimes.VMs[$VMName].TotalDuration += $Global:ExecutionTimes.VMs[$VMName].SnapshotDuration
        }
    }
    
    # Registrar etapa global
    if (-not $Global:ExecutionTimes.Steps.ContainsKey($StepName)) {
        $Global:ExecutionTimes.Steps[$StepName] = @()
    }
    $Global:ExecutionTimes.Steps[$StepName] += @{
        VMName = $VMName
        StartTime = $StartTime
        EndTime = $EndTime
        Duration = $duration
    }
}

# Função para verificar merge em andamento
function Test-VMMergeInProgress {
    param(
        [string]$VMName
    )
    
    try {
        $vm = Get-VM -Name $VMName -ErrorAction SilentlyContinue
        if (-not $vm) {
            return $false
        }
        
        # Verificar via Get-VHD
        try {
            $vhds = Get-VM -Name $VMName | Get-VMHardDiskDrive
            foreach ($vhd in $vhds) {
                $vhdInfo = Get-VHD -Path $vhd.Path -ErrorAction SilentlyContinue
                if ($vhdInfo -and $vhdInfo.ParentPath) {
                    return $true
                }
            }
        }
        catch {
            # Método alternativo: verificar arquivos .avhdx
            $disks = Get-VMHardDiskDrive -VMName $VMName
            foreach ($disk in $disks) {
                try {
                    $diskDir = Split-Path $disk.Path -Parent
                    $avhdxFiles = Get-ChildItem -Path $diskDir -Filter "*.avhdx" -ErrorAction SilentlyContinue
                    if ($avhdxFiles) {
                        return $true
                    }
                }
                catch {
                    continue
                }
            }
        }
        
        # Verificar ConsolidationRequired
        if ($vm.ConsolidationRequired -eq $true) {
            return $true
        }
        
        return $false
    }
    catch {
        return $true  # Em caso de erro, assume que há merge
    }
}

# 1. REMOVER TODOS OS SNAPSHOTS
Write-Host "`n=== ETAPA 1: REMOVENDO SNAPSHOTS EXISTENTES ===" -ForegroundColor Yellow
$removeStart = Get-Date

# Obter lista de VMs
$allVMs = Get-VM
$vmNames = $allVMs | Select-Object -ExpandProperty Name

if ($vmNames.Count -eq 0) {
    Write-Host "Nenhuma VM encontrada no host." -ForegroundColor Red
    exit 0
}

Write-Host "Encontradas $($vmNames.Count) VM(s) no host." -ForegroundColor Cyan

# Obter todos os snapshots
$allSnapshots = Get-VM | Get-VMSnapshot

# Inicializar tempos para todas as VMs
foreach ($vmName in $vmNames) {
    if (-not $Global:ExecutionTimes.VMs.ContainsKey($vmName)) {
        $Global:ExecutionTimes.VMs[$vmName] = @{
            MergeStart = $null
            MergeEnd = $null
            MergeDuration = $null
            SnapshotStart = $null
            SnapshotEnd = $null
            SnapshotDuration = $null
            TotalDuration = $null
        }
    }
}

# Identificar VMs que têm snapshots
$vmsWithSnapshots = @()
if ($allSnapshots) {
    $vmsWithSnapshots = $allSnapshots | Select-Object -ExpandProperty VMName -Unique
    
    Write-Host "Encontrados $($allSnapshots.Count) snapshot(s) para remover em $($vmsWithSnapshots.Count) VM(s)..." -ForegroundColor Cyan
    
    # Agrupar snapshots por VM
    $snapshotsByVM = $allSnapshots | Group-Object -Property VMName
    
    foreach ($vmGroup in $snapshotsByVM) {
        $vmName = $vmGroup.Name
        $vmSnapshots = $vmGroup.Group
        
        Write-Host "`nProcessando VM: '$vmName'" -ForegroundColor Cyan
        Write-Host "  Snapshots encontrados: $($vmSnapshots.Count)" -ForegroundColor Gray
        
        try {
            # Marcar início do merge para esta VM
            $mergeStartTime = Get-Date
            $Global:ExecutionTimes.VMs[$vmName].MergeStart = $mergeStartTime
            
            # Remover todos os snapshots desta VM
            $vmSnapshots | ForEach-Object {
                Write-Host "    Removendo: '$($_.Name)'" -ForegroundColor DarkGray
                Remove-VMSnapshot -VMSnapshot $_ -Confirm:$false -ErrorAction Stop
            }
            Write-Host "  ✓ Remoção de snapshots iniciada" -ForegroundColor Green
        }
        catch {
            Write-Host "  ✗ Erro ao remover snapshots: $_" -ForegroundColor Red
        }
    }
} else {
    Write-Host "Nenhum snapshot encontrado para remover." -ForegroundColor Green
}

$removeEnd = Get-Date
$removeDuration = $removeEnd - $removeStart
Register-ExecutionTime -StepName "RemocaoSnapshots" -StartTime $removeStart -EndTime $removeEnd
Write-Host "`nTempo de remoção: $(Format-TimeSpan -TimeSpan $removeDuration)" -ForegroundColor Cyan

# 2. AGUARDAR CONCLUSÃO DO MERGE
Write-Host "`n=== ETAPA 2: AGUARDANDO CONCLUSÃO DO MERGE ===" -ForegroundColor Yellow
Write-Host "O script NÃO continuará até que TODOS os merges sejam concluídos." -ForegroundColor Yellow
Write-Host "Pressione CTRL+C para cancelar se necessário.`n" -ForegroundColor Yellow

$mergeWaitStart = Get-Date

# Para VMs sem snapshots, marcar merge como já concluído
foreach ($vmName in $vmNames) {
    if ($vmName -notin $vmsWithSnapshots) {
        # VM não tinha snapshots, então não há merge para aguardar
        $Global:ExecutionTimes.VMs[$vmName].MergeStart = $removeStart
        $Global:ExecutionTimes.VMs[$vmName].MergeEnd = $removeStart
        $Global:ExecutionTimes.VMs[$vmName].MergeDuration = New-TimeSpan
        
        Register-ExecutionTime -StepName "Merge" -VMName $vmName `
            -StartTime $removeStart `
            -EndTime $removeStart
    }
}

# Lista de VMs que precisam aguardar merge (apenas as que tinham snapshots)
$vmsToWait = @($vmsWithSnapshots)
$vmsWithMerge = @($vmsWithSnapshots)
$cycleCount = 0
$mergeStatus = @{}

# Inicializar status de merge para cada VM que precisa aguardar
foreach ($vm in $vmsToWait) {
    $mergeStartTime = $Global:ExecutionTimes.VMs[$vm].MergeStart
    if ($null -eq $mergeStartTime) {
        $mergeStartTime = $removeStart
        $Global:ExecutionTimes.VMs[$vm].MergeStart = $mergeStartTime
    }
    
    $mergeStatus[$vm] = @{
        StartTime = $mergeStartTime
        EndTime = $null
        Duration = $null
        LastCheck = Get-Date
    }
}

if ($vmsWithMerge.Count -gt 0) {
    Write-Host "Aguardando merges para $($vmsWithMerge.Count) VM(s): $($vmsWithMerge -join ', ')" -ForegroundColor Cyan
    
    while ($vmsWithMerge.Count -gt 0) {
        $cycleCount++
        $currentTime = Get-Date
        
        $stillMerging = @()
        $completedThisCycle = @()
        
        foreach ($vmName in $vmsWithMerge) {
            $mergeInProgress = Test-VMMergeInProgress -VMName $vmName
            
            if ($mergeInProgress) {
                $stillMerging += $vmName
                
                # Atualizar último check
                $mergeStatus[$vmName].LastCheck = $currentTime
                
                # Mostrar status a cada 10 ciclos
                if ($cycleCount % 10 -eq 0) {
                    if ($mergeStatus[$vmName].StartTime) {
                        $elapsed = $currentTime - $mergeStatus[$vmName].StartTime
                        Write-Host "  VM '$vmName' em merge há $(Format-TimeSpan -TimeSpan $elapsed)..." -ForegroundColor Gray
                    }
                }
            }
            else {
                # Merge concluído para esta VM
                $mergeStatus[$vmName].EndTime = $currentTime
                if ($mergeStatus[$vmName].StartTime) {
                    $mergeStatus[$vmName].Duration = $currentTime - $mergeStatus[$vmName].StartTime
                } else {
                    $mergeStatus[$vmName].Duration = New-TimeSpan
                }
                
                # Registrar tempo do merge
                Register-ExecutionTime -StepName "Merge" -VMName $vmName `
                    -StartTime $mergeStatus[$vmName].StartTime `
                    -EndTime $mergeStatus[$vmName].EndTime
                
                $completedThisCycle += $vmName
                Write-Host "  ✓ Merge concluído para VM '$vmName' (tempo: $(Format-TimeSpan -TimeSpan $mergeStatus[$vmName].Duration))" -ForegroundColor Green
            }
        }
        
        # Atualizar lista de VMs com merge pendente
        $vmsWithMerge = $stillMerging
        
        if ($vmsWithMerge.Count -gt 0) {
            # Calcular e mostrar progresso
            $completedTotal = $vmsToWait.Count - $vmsWithMerge.Count
            $percentComplete = [math]::Min(99, ($completedTotal / $vmsToWait.Count * 100))
            
            # Calcular tempo decorrido do merge geral
            $mergeElapsed = (Get-Date) - $mergeWaitStart
            
            Write-Progress -Activity "AGUARDANDO CONCLUSÃO DO MERGE" `
                -Status "Concluído: $completedTotal/$($vmsToWait.Count) VMs" `
                -PercentComplete $percentComplete `
                -CurrentOperation "Aguardando $($vmsWithMerge.Count) VM(s) restantes"
            
            # Mostrar tempo decorrido do merge geral
            if ($cycleCount % 5 -eq 0) {
                Write-Host "`n[TEMPO DECORRIDO DO MERGE] $(Format-TimeSpan -TimeSpan $mergeElapsed)" -ForegroundColor Cyan
                Write-Host "[VMs RESTANTES] $($vmsWithMerge.Count): $($vmsWithMerge -join ', ')" -ForegroundColor Cyan
            }
            
            Write-Host "Aguardando $CheckInterval segundos para próxima verificação..." -ForegroundColor DarkGray
            Start-Sleep -Seconds $CheckInterval
        }
    }
    
    Write-Progress -Activity "AGUARDANDO CONCLUSÃO DO MERGE" -Completed
} else {
    Write-Host "Nenhuma VM com snapshots para aguardar merge." -ForegroundColor Green
}

$mergeWaitEnd = Get-Date
$mergeWaitDuration = $mergeWaitEnd - $mergeWaitStart
Register-ExecutionTime -StepName "EsperaMergeGeral" -StartTime $mergeWaitStart -EndTime $mergeWaitEnd

Write-Host "`n✓ TODOS os merges foram concluídos!" -ForegroundColor Green
Write-Host "Tempo total de espera do merge: $(Format-TimeSpan -TimeSpan $mergeWaitDuration)" -ForegroundColor Cyan

# 3. VERIFICAÇÃO FINAL DE MERGE
Write-Host "`n=== ETAPA 3: VERIFICAÇÃO FINAL DE MERGE ===" -ForegroundColor Yellow
$verificationStart = Get-Date

$allMergesComplete = $true
foreach ($vmName in $vmNames) {
    if (Test-VMMergeInProgress -VMName $vmName) {
        Write-Host "  ⚠️  Merge ainda detectado para VM '$vmName'. Aguardando 30 segundos..." -ForegroundColor Yellow
        $allMergesComplete = $false
        Start-Sleep -Seconds 30
        break
    }
}

$verificationEnd = Get-Date
$verificationDuration = $verificationEnd - $verificationStart
Register-ExecutionTime -StepName "VerificacaoFinal" -StartTime $verificationStart -EndTime $verificationEnd

if ($allMergesComplete) {
    Write-Host "✓ Verificação final concluída: todos os merges estão completos" -ForegroundColor Green
}

# 4. CRIAR NOVOS SNAPSHOTS
Write-Host "`n=== ETAPA 4: CRIANDO NOVOS SNAPSHOTS ===" -ForegroundColor Yellow
$snapshotStart = Get-Date

$createdSnapshots = 0
$failedSnapshots = 0
$snapshotDurations = @()

foreach ($vm in $allVMs) {
    # CORREÇÃO: Criar nome do snapshot no formato solicitado
    $snapshotName = "$($vm.Name) - ($(Get-Date -Format 'dd/MM/yyyy - HH:mm:ss'))"
    
    $vmSnapshotStart = Get-Date
    
    try {
        Write-Host "`nProcessando VM: '$($vm.Name)'" -ForegroundColor Cyan
        
        # Criar snapshot - CORREÇÃO: Removido o parâmetro -Description que não existe
        Write-Host "  Criando snapshot: '$snapshotName'" -ForegroundColor Gray
        $snapshotCreationStart = Get-Date
        
        $newSnapshot = Checkpoint-VM -Name $vm.Name -SnapshotName $snapshotName -ErrorAction Stop
        
        $snapshotCreationEnd = Get-Date
        $snapshotCreationDuration = $snapshotCreationEnd - $snapshotCreationStart
        
        # Registrar tempo do snapshot
        Register-ExecutionTime -StepName "Snapshot" -VMName $vm.Name `
            -StartTime $snapshotCreationStart -EndTime $snapshotCreationEnd
        
        Write-Host "  ✓ Snapshot criado com sucesso (tempo: $(Format-TimeSpan -TimeSpan $snapshotCreationDuration))" -ForegroundColor Green
        $createdSnapshots++
        
        # Adicionar à lista de durações
        $snapshotDurations += @{
            VMName = $vm.Name
            Duration = $snapshotCreationDuration
        }
    }
    catch {
        $vmSnapshotEnd = Get-Date
        $vmSnapshotDuration = $vmSnapshotEnd - $vmSnapshotStart
        
        Write-Host "  ✗ Erro ao criar snapshot: $_ (tempo decorrido: $(Format-TimeSpan -TimeSpan $vmSnapshotDuration))" -ForegroundColor Red
        $failedSnapshots++
    }
}

$snapshotEnd = Get-Date
$snapshotDuration = $snapshotEnd - $snapshotStart
Register-ExecutionTime -StepName "CriacaoSnapshotsGeral" -StartTime $snapshotStart -EndTime $snapshotEnd

# 5. FINALIZAR EXECUÇÃO
$Global:ExecutionTimes.TotalEnd = Get-Date
$Global:ExecutionTimes.TotalDuration = $Global:ExecutionTimes.TotalEnd - $Global:ExecutionTimes.TotalStart

# 6. RELATÓRIO DETALHADO DE TEMPOS
Write-Host "`n=== RELATÓRIO DETALHADO DE TEMPOS ===" -ForegroundColor Cyan
 

# Tempo total
Write-Host "`n[ TEMPO TOTAL DA EXECUÇÃO ]" -ForegroundColor Yellow
Write-Host "Início: $($Global:ExecutionTimes.TotalStart.ToString('dd/MM/yyyy HH:mm:ss'))" -ForegroundColor Gray
Write-Host "Fim:    $($Global:ExecutionTimes.TotalEnd.ToString('dd/MM/yyyy HH:mm:ss'))" -ForegroundColor Gray
Write-Host "Duração: $(Format-TimeSpan -TimeSpan $Global:ExecutionTimes.TotalDuration)" -ForegroundColor Green

# Tempo por etapa
Write-Host "`n[ TEMPO POR ETAPA ]" -ForegroundColor Yellow
 

$stepOrder = @("RemocaoSnapshots", "EsperaMergeGeral", "VerificacaoFinal", "CriacaoSnapshotsGeral")
foreach ($step in $stepOrder) {
    if ($Global:ExecutionTimes.Steps.ContainsKey($step)) {
        $stepData = $Global:ExecutionTimes.Steps[$step] | Select-Object -First 1
        if ($stepData.Duration) {
            Write-Host "$($step.PadRight(20)): $(Format-TimeSpan -TimeSpan $stepData.Duration)" -ForegroundColor Gray
        }
    }
}

# Tempo de merge por VM
Write-Host "`n[ TEMPO DE MERGE POR VM ]" -ForegroundColor Yellow
 

# Ordenar VMs pelo tempo de merge (maior primeiro)
$sortedMergeVMs = @()
foreach ($vmName in $vmNames) {
    if ($Global:ExecutionTimes.VMs[$vmName] -and $Global:ExecutionTimes.VMs[$vmName].MergeDuration) {
        $sortedMergeVMs += [PSCustomObject]@{
            VMName = $vmName
            Duration = $Global:ExecutionTimes.VMs[$vmName].MergeDuration
        }
    }
}

if ($sortedMergeVMs.Count -gt 0) {
    $sortedMergeVMs = $sortedMergeVMs | Sort-Object Duration -Descending
    $totalMergeTime = New-TimeSpan
    foreach ($vm in $sortedMergeVMs) {
        Write-Host "$($vm.VMName.PadRight(30)): $(Format-TimeSpan -TimeSpan $vm.Duration)" -ForegroundColor Gray
        $totalMergeTime += $vm.Duration
    }
     
    Write-Host "TEMPO TOTAL DE MERGE (todas VMs): $(Format-TimeSpan -TimeSpan $totalMergeTime)" -ForegroundColor Green
} else {
    Write-Host "Nenhum tempo de merge registrado." -ForegroundColor Gray
}

# Tempo de snapshot por VM
Write-Host "`n[ TEMPO DE CRIAÇÃO DE SNAPSHOT POR VM ]" -ForegroundColor Yellow
 

# Ordenar VMs pelo tempo de snapshot (maior primeiro)
$sortedSnapshotVMs = @()
foreach ($vmName in $vmNames) {
    if ($Global:ExecutionTimes.VMs[$vmName] -and $Global:ExecutionTimes.VMs[$vmName].SnapshotDuration) {
        $sortedSnapshotVMs += [PSCustomObject]@{
            VMName = $vmName
            Duration = $Global:ExecutionTimes.VMs[$vmName].SnapshotDuration
        }
    }
}

if ($sortedSnapshotVMs.Count -gt 0) {
    $sortedSnapshotVMs = $sortedSnapshotVMs | Sort-Object Duration -Descending
    $totalSnapshotTime = New-TimeSpan
    foreach ($vm in $sortedSnapshotVMs) {
        Write-Host "$($vm.VMName.PadRight(30)): $(Format-TimeSpan -TimeSpan $vm.Duration)" -ForegroundColor Gray
        $totalSnapshotTime += $vm.Duration
    }
     
    Write-Host "TEMPO TOTAL DE SNAPSHOT (todas VMs): $(Format-TimeSpan -TimeSpan $totalSnapshotTime)" -ForegroundColor Green
} else {
    Write-Host "Nenhum tempo de snapshot registrado." -ForegroundColor Gray
}

# Estatísticas gerais
Write-Host "`n[ ESTATÍSTICAS GERAIS ]" -ForegroundColor Yellow
 

Write-Host "Total de VMs processadas: $($vmNames.Count)" -ForegroundColor Gray
Write-Host "VMs com snapshots removidos: $($vmsWithSnapshots.Count)" -ForegroundColor Gray
Write-Host "Snapshots removidos: $($allSnapshots.Count)" -ForegroundColor Gray
Write-Host "Snapshots criados: $createdSnapshots" -ForegroundColor $(if ($createdSnapshots -gt 0) { "Green" } else { "Gray" })
Write-Host "Falhas na criação: $failedSnapshots" -ForegroundColor $(if ($failedSnapshots -gt 0) { "Red" } else { "Gray" })

# Distribuição de tempo
if ($Global:ExecutionTimes.TotalDuration -and $Global:ExecutionTimes.TotalDuration.TotalSeconds -gt 0) {
    $mergePercent = ($mergeWaitDuration.TotalSeconds / $Global:ExecutionTimes.TotalDuration.TotalSeconds * 100)
    $snapshotPercent = ($snapshotDuration.TotalSeconds / $Global:ExecutionTimes.TotalDuration.TotalSeconds * 100)
    
    Write-Host "`n[ DISTRIBUIÇÃO DO TEMPO ]" -ForegroundColor Yellow
    Write-Host "Espera de merge:   $([math]::Round($mergePercent, 1))% do tempo total" -ForegroundColor Gray
    Write-Host "Criação snapshots: $([math]::Round($snapshotPercent, 1))% do tempo total" -ForegroundColor Gray
}

# Exportar para CSV (opcional)
Write-Host "`n[ EXPORTANDO DADOS DE TEMPO ]" -ForegroundColor Yellow
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$csvPath = "C:\Temp\HyperV_Snapshot_Times_$timestamp.csv"

try {
    $exportData = @()
    foreach ($vmName in $vmNames) {
        if ($Global:ExecutionTimes.VMs[$vmName]) {
            $vmData = $Global:ExecutionTimes.VMs[$vmName]
            
            $exportData += [PSCustomObject]@{
                VMName = $vmName
                MergeStart = if ($vmData.MergeStart) { $vmData.MergeStart.ToString('dd/MM/yyyy HH:mm:ss') } else { "" }
                MergeEnd = if ($vmData.MergeEnd) { $vmData.MergeEnd.ToString('dd/MM/yyyy HH:mm:ss') } else { "" }
                MergeDurationSeconds = if ($vmData.MergeDuration) { [math]::Round($vmData.MergeDuration.TotalSeconds, 2) } else { 0 }
                MergeDurationFormatted = if ($vmData.MergeDuration) { Format-TimeSpan -TimeSpan $vmData.MergeDuration } else { "00:00:00" }
                SnapshotStart = if ($vmData.SnapshotStart) { $vmData.SnapshotStart.ToString('dd/MM/yyyy HH:mm:ss') } else { "" }
                SnapshotEnd = if ($vmData.SnapshotEnd) { $vmData.SnapshotEnd.ToString('dd/MM/yyyy HH:mm:ss') } else { "" }
                SnapshotDurationSeconds = if ($vmData.SnapshotDuration) { [math]::Round($vmData.SnapshotDuration.TotalSeconds, 2) } else { 0 }
                SnapshotDurationFormatted = if ($vmData.SnapshotDuration) { Format-TimeSpan -TimeSpan $vmData.SnapshotDuration } else { "00:00:00" }
                TotalDurationSeconds = if ($vmData.TotalDuration) { [math]::Round($vmData.TotalDuration.TotalSeconds, 2) } else { 0 }
                TotalDurationFormatted = if ($vmData.TotalDuration) { Format-TimeSpan -TimeSpan $vmData.TotalDuration } else { "00:00:00" }
            }
        }
    }
    
    # Adicionar dados gerais
    $exportData += [PSCustomObject]@{
        VMName = "TOTAL_GERAL"
        MergeStart = $Global:ExecutionTimes.TotalStart.ToString('dd/MM/yyyy HH:mm:ss')
        MergeEnd = $Global:ExecutionTimes.TotalEnd.ToString('dd/MM/yyyy HH:mm:ss')
        MergeDurationSeconds = [math]::Round($Global:ExecutionTimes.TotalDuration.TotalSeconds, 2)
        MergeDurationFormatted = Format-TimeSpan -TimeSpan $Global:ExecutionTimes.TotalDuration
        SnapshotStart = ""
        SnapshotEnd = ""
        SnapshotDurationSeconds = ""
        SnapshotDurationFormatted = ""
        TotalDurationSeconds = [math]::Round($Global:ExecutionTimes.TotalDuration.TotalSeconds, 2)
        TotalDurationFormatted = Format-TimeSpan -TimeSpan $Global:ExecutionTimes.TotalDuration
    }
    
    # Criar diretório se não existir
    if (-not (Test-Path "C:\Temp")) {
        New-Item -ItemType Directory -Path "C:\Temp" -Force | Out-Null
    }
    
    $exportData | Export-Csv -Path $csvPath -NoTypeInformation -Encoding UTF8
    Write-Host "✓ Dados exportados para: $csvPath" -ForegroundColor Green
}
catch {
    Write-Host "⚠️  Não foi possível exportar dados CSV: $_" -ForegroundColor Yellow
}

Write-Host "`n✓ Script concluído com sucesso!" -ForegroundColor Green
Pause
