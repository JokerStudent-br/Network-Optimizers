#!/usr/bin/env bash
# PC Facilitado - Otimizador de Rede para Debian
# Requer Bash, sudo/root e (para ajustes Wi-Fi) NetworkManager/nmcli.
# Não altera DNS, MTU, IPv6, firewall, VPN, roteador ou parâmetros TCP globais.

set -Eeuo pipefail
umask 077

APP_NAME="PC Facilitado - Otimizador de Rede (Debian)"
STATE_DIR="/var/lib/pcf-network-optimizer"
BACKUP_FILE="$STATE_DIR/backup.env"
REPORT_DIR=""
REPORT_FILE=""
CS2_TARGET=""

# Reabre com privilégios administrativos, preservando a identificação do usuário.
if [[ "${EUID}" -ne 0 ]]; then
    if ! command -v sudo >/dev/null 2>&1; then
        echo "Este programa precisa de privilégios administrativos. Instale/configure sudo ou execute como root."
        exit 1
    fi
    exec sudo bash "$0" "$@"
fi

REAL_USER="${SUDO_USER:-root}"
if [[ "$REAL_USER" == "root" ]]; then
    REAL_HOME="/root"
else
    REAL_HOME="$(getent passwd "$REAL_USER" | cut -d: -f6)"
    [[ -n "$REAL_HOME" && -d "$REAL_HOME" ]] || REAL_HOME="/root"
fi
REPORT_DIR="$REAL_HOME/NetworkOptimizer-Reports"
mkdir -p "$STATE_DIR" "$REPORT_DIR"
chmod 700 "$STATE_DIR"
chown "$REAL_USER":"$(id -gn "$REAL_USER" 2>/dev/null || echo "$REAL_USER")" "$REPORT_DIR" 2>/dev/null || true

if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    if [[ "debian" == "fedora" ]]; then
        if [[ "${ID:-}" != "fedora" && "${ID_LIKE:-}" != *fedora* ]]; then
            echo "Aviso: este arquivo foi preparado para Fedora e derivados. Sistema detectado: ${PRETTY_NAME:-desconhecido}."
            read -r -p "Deseja continuar mesmo assim? [s/N] " ans
            [[ "$ans" =~ ^[sS]$ ]] || exit 0
        fi
    else
        if [[ "${ID:-}" != "debian" && "${ID_LIKE:-}" != *debian* ]]; then
            echo "Aviso: este arquivo foi preparado para Debian e derivados. Sistema detectado: ${PRETTY_NAME:-desconhecido}."
            read -r -p "Deseja continuar mesmo assim? [s/N] " ans
            [[ "$ans" =~ ^[sS]$ ]] || exit 0
        fi
    fi
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
REPORT_FILE="$REPORT_DIR/relatorio-$STAMP.txt"
: > "$REPORT_FILE"
chown "$REAL_USER":"$(id -gn "$REAL_USER" 2>/dev/null || echo "$REAL_USER")" "$REPORT_FILE" 2>/dev/null || true

log() {
    printf '%s\n' "$*" | tee -a "$REPORT_FILE"
}

state_value() {
    local key="$1"
    [[ -f "$BACKUP_FILE" ]] || return 0
    awk -F= -v k="$key" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' "$BACKUP_FILE"
}

show_header() {
    echo
    echo "=============================================================="
    echo " $APP_NAME"
    echo "=============================================================="
    echo "Relatório: $REPORT_FILE"
    echo "Backup/restauração: $BACKUP_FILE"
    echo
    echo "Este programa não promete reduzir o ping: ele mede a rota e"
    echo "aplica somente ajustes limitados, documentados e reversíveis."
    echo
}

ask_cs2_target() {
    read -r -p "IP ou domínio do servidor CS2 (Enter para pular): " CS2_TARGET
    if [[ -n "$CS2_TARGET" && ! "$CS2_TARGET" =~ ^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$ ]]; then
        echo "Formato não reconhecido; teste específico do CS2 será ignorado."
        CS2_TARGET=""
    fi
}

ping_test() {
    local label="$1" target="$2"
    [[ -n "$target" ]] || return 0
    log ""
    log "--- Ping: $label ($target), 8 tentativas ---"
    ping -c 8 -W 1 -- "$target" 2>&1 | tee -a "$REPORT_FILE" || true
}

run_diagnostics() {
    local phase="$1" gateway="" iface=""
    log ""
    log "################ DIAGNÓSTICO: $phase ################"
    log "Data: $(date --iso-8601=seconds 2>/dev/null || date)"
    log "Sistema: ${PRETTY_NAME:-Debian}"
    log "Kernel: $(uname -r)"
    log ""
    log "--- Rota padrão ---"
    ip -4 route show default 2>&1 | tee -a "$REPORT_FILE" || true
    gateway="$(ip -4 route show default 2>/dev/null | awk 'NR == 1 {print $3}')"
    iface="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')"
    log "Interface usada para 1.1.1.1: ${iface:-não identificada}"
    if command -v nmcli >/dev/null 2>&1; then
        log ""
        log "--- Dispositivos NetworkManager ---"
        nmcli -f DEVICE,TYPE,STATE,CONNECTION device status 2>&1 | tee -a "$REPORT_FILE" || true
    fi
    if [[ -n "$iface" && -d "/sys/class/net/$iface" ]]; then
        log ""
        log "--- Interface / link ---"
        ip -s link show dev "$iface" 2>&1 | tee -a "$REPORT_FILE" || true
        if command -v ethtool >/dev/null 2>&1; then
            ethtool "$iface" 2>&1 | grep -E 'Speed:|Duplex:|Auto-negotiation:|Link detected:' | tee -a "$REPORT_FILE" || true
        fi
    fi
    ping_test "gateway local" "$gateway"
    ping_test "Cloudflare DNS (referência externa)" "1.1.1.1"
    ping_test "servidor CS2 informado" "$CS2_TARGET"
    log ""
    log "Nota: ICMP pode ser filtrado ou priorizado de forma diferente do tráfego UDP do jogo."
    log "O ping a 1.1.1.1 não representa o ping do servidor CS2."
}

install_mtr_if_approved() {
    if command -v mtr >/dev/null 2>&1; then
        log "mtr já está instalado."
        return 0
    fi
    echo
    echo "Ferramenta opcional que o modo avançado pode instalar:"
    echo "  mtr - combina traceroute e ping para observar a rota e possíveis perdas por salto."
    echo "Ela não acelera a conexão; apenas melhora o diagnóstico."
    echo "Pacote: mtr-tiny"
    read -r -p "Autoriza instalar esse pacote gratuito usando apt? [s/N] " consent
    if [[ "$consent" =~ ^[sS]$ ]]; then
        log "Autorização recebida para instalar mtr-tiny."
        apt-get update && apt-get install -y mtr-tiny
        if command -v mtr >/dev/null 2>&1; then
            log "mtr instalado com sucesso."
        else
            log "Não foi possível confirmar a instalação do mtr; o restante do diagnóstico continuará."
        fi
    else
        log "Instalação do mtr recusada pelo usuário. Nenhum pacote foi instalado."
    fi
}

run_advanced_route() {
    local target="${CS2_TARGET:-1.1.1.1}"
    if command -v mtr >/dev/null 2>&1; then
        log ""
        log "--- Rota avançada com mtr: $target (10 ciclos) ---"
        mtr --report --wide --report-cycles 10 "$target" 2>&1 | tee -a "$REPORT_FILE" || true
        log "A perda indicada em saltos intermediários, isoladamente, não prova perda fim a fim."
    else
        log "mtr não está disponível; diagnóstico de rota avançado foi ignorado."
    fi
}

apply_wifi_optimization() {
    local iface uuid old_power
    if [[ -f "$BACKUP_FILE" ]]; then
        log "Já existe um backup pendente. Para evitar sobrescrevê-lo, restaure primeiro (opção 2)."
        return 0
    fi
    if ! command -v nmcli >/dev/null 2>&1; then
        log "NetworkManager/nmcli não encontrado. Nenhuma configuração foi alterada."
        return 0
    fi
    iface="$(nmcli -t -f DEVICE,TYPE,STATE device status 2>/dev/null | awk -F: '$2 == "wifi" && $3 == "connected" {print $1; exit}')"
    if [[ -z "$iface" ]]; then
        log "Nenhuma interface Wi-Fi conectada foi detectada. Nenhuma alteração foi necessária."
        return 0
    fi
    uuid="$(nmcli -g GENERAL.CON-UUID device show "$iface" 2>/dev/null | head -n1 || true)"
    if [[ -z "$uuid" || "$uuid" == "--" ]]; then
        log "Não foi possível identificar o perfil Wi-Fi ativo. Nenhuma alteração foi feita."
        return 0
    fi
    old_power="$(nmcli -g 802-11-wireless.powersave connection show uuid "$uuid" 2>/dev/null | head -n1 || true)"
    [[ "$old_power" == "--" ]] && old_power=""
    if [[ "$old_power" == "disable" || "$old_power" == "2" ]]; then
        log "O perfil Wi-Fi já está com economia de energia desativada. Nenhuma alteração necessária."
        return 0
    fi
    # O backup é gravado ANTES de alterar o perfil.
    local tmp="$STATE_DIR/backup.env.tmp"
    {
        printf 'format=1\n'
        printf 'created=%s\n' "$(date --iso-8601=seconds 2>/dev/null || date)"
        printf 'profile_changed=yes\n'
        printf 'wifi_uuid=%s\n' "$uuid"
        printf 'wifi_interface=%s\n' "$iface"
        printf 'wifi_old_powersave=%s\n' "$old_power"
    } > "$tmp"
    chmod 600 "$tmp"
    mv "$tmp" "$BACKUP_FILE"
    if nmcli connection modify uuid "$uuid" 802-11-wireless.powersave 2; then
        log "Ajuste aplicado ao perfil Wi-Fi: economia de energia desativada (NetworkManager)."
        if nmcli device reapply "$iface" >/dev/null 2>&1; then
            log "NetworkManager reaplicou o ajuste à interface ativa sem solicitar reconexão."
        else
            log "O perfil foi salvo; a interface pode aplicar o ajuste na próxima reconexão."
        fi
        log "Valor original guardado no backup para restauração."
    else
        log "Falha ao alterar o perfil Wi-Fi. O backup foi mantido por segurança; use a opção 2."
    fi
}

restore_changes() {
    local changed uuid old iface failed=0 value
    if [[ ! -f "$BACKUP_FILE" ]]; then
        echo "Não há backup pendente. Nada para restaurar."
        return 0
    fi
    echo
    echo "Backup encontrado. O programa tentará restaurar somente as configurações que ele próprio alterou."
    changed="$(state_value profile_changed)"
    uuid="$(state_value wifi_uuid)"
    old="$(state_value wifi_old_powersave)"
    iface="$(state_value wifi_interface)"
    if [[ "$changed" == "yes" ]]; then
        if ! command -v nmcli >/dev/null 2>&1; then
            log "ERRO: nmcli não está disponível; backup mantido."
            return 1
        fi
        if [[ -n "$old" ]]; then value="$old"; else value=""; fi
        if nmcli connection modify uuid "$uuid" 802-11-wireless.powersave "$value"; then
            log "Perfil Wi-Fi restaurado para o valor original: ${old:-padrão/não definido}."
            if [[ -n "$iface" ]] && nmcli device status 2>/dev/null | grep -q "^$iface[[:space:]]"; then
                nmcli device reapply "$iface" >/dev/null 2>&1 || true
            fi
        else
            log "ERRO: não foi possível restaurar o perfil Wi-Fi. Backup mantido."
            failed=1
        fi
    fi
    if [[ "$failed" -eq 0 ]]; then
        rm -f "$BACKUP_FILE"
        log "Restauração concluída. Backup removido após sucesso."
    else
        log "Restauração incompleta. Não apague o backup; tente novamente após resolver o erro."
        return 1
    fi
}

show_header
while true; do
    echo "MENU"
    echo "  0 - Otimização padrão (ajuste Wi-Fi reversível + medições)"
    echo "  1 - Otimização avançada (padrão + rota detalhada; pode pedir autorização para instalar mtr)"
    echo "  2 - Restaurar configurações anteriores"
    echo "  3 - Sair"
    read -r -p "Escolha: " choice
    case "$choice" in
        0|1)
            if [[ -f "$BACKUP_FILE" ]]; then
                echo "Existe um backup pendente. A otimização não sobrescreverá esse backup."
                echo "Use a opção 2 para restaurar antes de aplicar novas mudanças."
            fi
            ask_cs2_target
            run_diagnostics "ANTES da otimização"
            if [[ "$choice" == "1" ]]; then
                install_mtr_if_approved || true
            fi
            apply_wifi_optimization
            run_diagnostics "DEPOIS da otimização"
            if [[ "$choice" == "1" ]]; then run_advanced_route; fi
            log ""
            log "Finalizado. Relatório salvo em: $REPORT_FILE"
            log "Para desfazer ajustes, execute novamente e selecione 2."
            read -r -p "Pressione Enter para voltar ao menu... " _
            ;;
        2)
            restore_changes
            read -r -p "Pressione Enter para voltar ao menu... " _
            ;;
        3)
            echo "Relatório desta sessão: $REPORT_FILE"
            exit 0
            ;;
        *) echo "Opção inválida." ;;
    esac
done
