# Hyper-V Snapshot Manager

[![PowerShell](https://img.shields.io/badge/PowerShell-5.1+-blue.svg)](https://docs.microsoft.com/en-us/powershell/)
[![Hyper-V](https://img.shields.io/badge/Hyper--V-Required-8A2BE2.svg)](https://docs.microsoft.com/en-us/windows-server/virtualization/hyper-v/hyper-v-technology-overview)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

> Uma solução PowerShell automatizada para gerenciamento de snapshots em ambientes Hyper-V com controle de tempo detalhado e verificação de merges.

## 📋 Visão Geral

O **Hyper-V Snapshot Manager** é uma ferramenta PowerShell avançada projetada para automatizar o ciclo completo de gerenciamento de snapshots em ambientes Hyper-V. O script remove todos os snapshots existentes, aguarda a consolidação completa (merge) e cria novos snapshots padronizados, tudo com monitoramento detalhado de tempo e relatórios.

### 🎯 Casos de Uso

- **Manutenção regular de snapshots**: Rotina semanal/mensal de limpeza e criação de novos snapshots
- **Pré-implantação**: Criação de snapshots consistentes antes de atualizações críticas
- **Ambientes de teste**: Reset de ambientes para um estado conhecido
- **Monitoramento de desempenho**: Identificação de VMs com tempos de merge/snapshot anômalos

## ✨ Funcionalidades

### 🔄 Gerenciamento Completo de Snapshots
- **Remoção segura**: Remove todos os snapshots existentes de todas as VMs
- **Verificação de merge**: Aguarda indefinidamente até que todos os merges sejam concluídos
- **Criação padronizada**: Cria novos snapshots com nomenclatura consistente

### ⏱️ Monitoramento de Tempo Detalhado
- **Tempo total de execução**: Medição do tempo completo do processo
- **Tempo por VM**: Medição individual para cada máquina virtual
- **Tempo por etapa**: Separação entre remoção, merge e criação
- **Distribuição percentual**: Análise de onde o tempo é gasto

### 📊 Relatórios Completos
- **Console**: Relatório colorido e formatado em tempo real
- **CSV**: Exportação completa dos dados para análise posterior
- **Estatísticas**: Resumo de sucessos, falhas e tempos

### 🛡️ Robustez e Confiabilidade
- **Tratamento de erros**: Continua operação mesmo com falhas individuais
- **Verificação redundante**: Múltiplos métodos para detecção de merge
- **Logging detalhado**: Informações em tempo real sobre cada etapa

## 📦 Pré-requisitos

### Requisitos do Sistema
- **Windows Server** 2012 R2 ou superior (com Hyper-V)
- **PowerShell** 5.1 ou superior
- **Módulo Hyper-V** instalado e habilitado
- **Permissões de Administrador** no host Hyper-V

## 📖 Como Usar

### Execução como Administrador
```powershell
# Método 1: Menu de contexto
# Clique direito no script > "Executar como Administrador"

# Método 2: Linha de comando
Start-Process PowerShell -Verb RunAs -ArgumentList "-File C:\Scripts\HyperV-SnapshotManager.ps1"
```

### Parâmetros Personalizáveis
Edite as variáveis no início do script para personalizar:
```powershell
# Configurações (linhas 15-20)
$CheckInterval = 30              # Intervalo de verificação de merge (segundos)
$SnapshotDateFormat = "dd/MM/yyyy - HH:mm:ss"  # Formato da data no nome
```

### Agendamento Automático
```powershell
# Criar tarefa agendada para execução diária às 02:00
$action = New-ScheduledTaskAction -Execute "PowerShell.exe" `
    -Argument "-NoProfile -ExecutionPolicy Bypass -File C:\Scripts\HyperV-SnapshotManager.ps1"
$trigger = New-ScheduledTaskTrigger -Daily -At 2am
$principal = New-ScheduledTaskPrincipal -UserId "NT AUTHORITY\SYSTEM" -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName "HyperV Snapshot Management" `
    -Action $action -Trigger $trigger -Principal $principal
```

## 📝 Exemplo de Saída

### Console Output
```
=== INÍCIO DA EXECUÇÃO: 01/12/2024 22:00:00 ===

=== ETAPA 1: REMOVENDO SNAPSHOTS EXISTENTES ===
Encontradas 8 VM(s) no host.
Encontrados 15 snapshot(s) para remover em 5 VM(s)...

=== ETAPA 2: AGUARDANDO CONCLUSÃO DO MERGE ===
Aguardando merges para 5 VM(s): VM-SQL-01, VM-WEB-01, VM-DC-01...

=== ETAPA 3: CRIANDO NOVOS SNAPSHOTS ===
✓ Snapshot criado: VM-SQL-01 - (01/12/2024 - 22:15:30)

=== RELATÓRIO DETALHADO DE TEMPOS ===
TEMPO TOTAL DA EXECUÇÃO: 1h 25m 30s

TEMPO DE MERGE POR VM:
VM-SQL-01                    : 45m 30s
VM-WEB-01                    : 30m 15s
VM-DC-01                     : 15m 45s

Snapshots criados: 8/8
Falhas na criação: 0
```

### Exportação CSV
O script gera automaticamente um arquivo CSV com todos os dados de tempo:
```
C:\Temp\HyperV_Snapshot_Times_20241201_221530.csv
```

## ⚙️ Funcionamento Interno

### Fluxo do Processo
1. **Inicialização**: Verifica pré-requisitos e coleta informações das VMs
2. **Remoção de Snapshots**: Remove todos os snapshots existentes
3. **Monitoramento de Merge**: Aguarda consolidação completa dos arquivos .avhdx
4. **Criação de Snapshots**: Cria novos snapshots com nomenclatura padronizada
5. **Geração de Relatórios**: Produz relatórios detalhados no console e CSV

### Algoritmo de Verificação de Merge
O script utiliza múltiplos métodos para detectar merges em andamento:
- **Análise de ParentPath**: Verifica se discos VHDX têm caminhos pai
- **Monitoramento de Arquivos**: Detecta arquivos .avhdx em uso
- **ConsolidationRequired**: Utiliza propriedade nativa do Hyper-V
- **Tentativas de Acesso**: Tenta abrir arquivos com exclusividade

### Tratamento de Erros
- **Erros por VM**: Falhas em VMs individuais não interrompem o processo
- **Fallbacks Automáticos**: Métodos alternativos quando técnicas primárias falham
- **Logging Detalhado**: Informações precisas para troubleshooting

## 🧪 Testes e Validação

### Ambiente de Teste Recomendado
1. **VM isolada** com poucos snapshots para testes iniciais
2. **Horário de baixa utilização** para evitar impacto em produção
3. **Backup completo** antes da primeira execução em produção

### Validação de Resultados
```powershell
# Verificar snapshots após execução
Get-VM | Get-VMSnapshot | Select-Object VMName, Name, CreationTime
```

## ⚠️ Considerações Importantes

### Limitações Conhecidas
- **Tempo de merge**: Pode levar horas para VMs com muitos snapshots ou discos grandes
- **Espaço em disco**: Merge requer espaço livre adicional no volume
- **Performance**: Snapshots podem impactar performance de VMs durante o merge

### Melhores Práticas
1. **Execute fora do horário comercial** para minimizar impacto
2. **Monitore o espaço em disco** durante o processo
3. **Teste em ambiente não crítico** antes de produção
4. **Mantenha backups regulares** independentes de snapshots

### Avisos de Segurança
⚠️ **Snapshots não são backups!** Eles não substituem uma solução de backup adequada.

## 🔄 Compatibilidade

| Versão Hyper-V | Compatível | Observações |
|----------------|------------|-------------|
| 2012 R2        | ✅         | Funcionalidades básicas |
| 2016           | ✅         | Suporte completo |
| 2019           | ✅         | Suporte completo |
| 2022           | ✅         | Suporte completo |

## 🤝 Contribuindo

Contribuições são bem-vindas! Siga estes passos:

1. **Fork o repositório**
2. **Crie uma branch** 
3. **Commit suas mudanças**
4. **Push para a branch** 
5. **Abra um Pull Request**

### Áreas para Contribuição
- [ ] Adição de suporte a clusters Hyper-V
- [ ] Suporte a múltiplos hosts simultâneos

## 📄 Licença

Este projeto está licenciado sob a Licença MIT - veja o arquivo [LICENSE](LICENSE) para detalhes.

## 👨‍💻 Autor

**Bruno Girardi** - [GitHub](https://github.com/bsgirardi) - [LinkedIn](https://linkedin.com/in/brunosgirardi)

---

⭐ **Se este projeto foi útil, considere dar uma estrela no GitHub!**

---
