#!/bin/bash

set -u

# ==============================
# HP Victus Fan Control
# Sadece fan kontrolü
# ==============================

HP_HWMON=""
CPU_HWMON=""
NVIDIA_AVAILABLE=0
NOTIFY_USER="alper"
NOTIFY_UID=$(id -u "$NOTIFY_USER")
AGGRESSIVE_FLAG="/run/user/$NOTIFY_UID/victus-fan-aggressive"

# Systemd servisi içinden masaüstü bildirimi gönder.
notify_critical() {
    local message="$1"
    local user_uid
    user_uid=$(id -u "$NOTIFY_USER" 2>/dev/null) || return 0

    if command -v notify-send >/dev/null 2>&1 && [ -S "/run/user/$user_uid/bus" ]; then
        runuser -u "$NOTIFY_USER" -- env \
            DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$user_uid/bus" \
            notify-send --urgency=critical "Fan kontrolü" "$message" || true
    else
        logger -t victus-fan "$message"
    fi
}

# HP hwmon'u bul
for hwmon in /sys/class/hwmon/hwmon*; do
    [ -f "$hwmon/name" ] || continue
    if [ "$(cat "$hwmon/name")" = "hp" ]; then
        HP_HWMON="$hwmon"
        break
    fi
done

# Yalnızca NVIDIA GPU sıcaklığı okunur; AMD hwmon sensörleri kullanılmaz.
if command -v nvidia-smi >/dev/null 2>&1 &&
   nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits >/dev/null 2>&1; then
    NVIDIA_AVAILABLE=1
fi

# CPU k10temp hwmon'u bul
for hwmon in /sys/class/hwmon/hwmon*; do
    [ -f "$hwmon/name" ] || continue
    if [ "$(cat "$hwmon/name")" = "k10temp" ]; then
        CPU_HWMON="$hwmon"
        break
    fi
done

if [ -z "$HP_HWMON" ]; then
    echo "HATA: HP hwmon bulunamadı!"
    exit 1
fi

if [ -z "$CPU_HWMON" ]; then
    echo "HATA: k10temp CPU sensörü bulunamadı!"
    exit 1
fi

PWM_ENABLE="$HP_HWMON/pwm1_enable"
PWM="$HP_HWMON/pwm1"
STATUS_FILE="/run/victus-fan-status"

# CPU sıcaklık sensörünü bul
TEMP_FILE=""

for file in "$CPU_HWMON"/temp*_input; do
    [ -f "$file" ] || continue
    TEMP_FILE="$file"
    break
done

if [ -z "$TEMP_FILE" ]; then
    echo "HATA: CPU sıcaklık sensörü bulunamadı!"
    exit 1
fi

if [ "$NVIDIA_AVAILABLE" -eq 0 ]; then
    echo "HATA: NVIDIA GPU sıcaklığı okunamadı (nvidia-smi erişilemiyor)"
    exit 1
fi

# Çıkarken fan kontrolünü EC'ye geri ver
cleanup() {
    echo
    echo "Fan kontrolü otomatiğe bırakılıyor..."
    echo 2 > "$PWM_ENABLE" 2>/dev/null || true
    exit 0
}

trap cleanup INT TERM EXIT

# Manuel fan kontrolünü etkinleştir
echo 1 > "$PWM_ENABLE" || {
    echo "HATA: Manuel fan kontrolü etkinleştirilemedi!"
    exit 1
}

echo "=================================="
echo " HP Victus Fan Control"
echo "=================================="
echo "CPU sensörü : $TEMP_FILE"
echo "GPU sensörü : NVIDIA (nvidia-smi)"
echo "HP hwmon    : $HP_HWMON"
echo
echo "Ctrl+C = Fan kontrolünü otomatiğe bırak"
echo

LAST_PWM=""
LOWER_COUNT=0
LOWER_CONFIRMATIONS=5
CPU_ALERTED=0
GPU_ALERTED=0
AGGRESSIVE_MODE=0

while true; do

    # CPU sıcaklığını °C olarak oku
    RAW_TEMP=$(cat "$TEMP_FILE" 2>/dev/null || echo 0)
    TEMP=$((RAW_TEMP / 1000))

    GPU_TEMP=-1
    GPU_TEMP=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | head -n 1)
    case "$GPU_TEMP" in
        ''|*[!0-9]*) GPU_TEMP=-1 ;;
    esac

    if [ -e "$AGGRESSIVE_FLAG" ]; then
        AGGRESSIVE_MODE=1
    else
        AGGRESSIVE_MODE=0
    fi

    # Eşik aşıldığında bir kez bildir; sıcaklık düşünce yeni uyarıya izin ver.
    if [ "$TEMP" -ge 75 ]; then
        if [ "$CPU_ALERTED" -eq 0 ]; then
            notify_critical "İşlemcinin sıcaklığı ${TEMP}°C oldu, anasını satayım!"
            CPU_ALERTED=1
        fi
    elif [ "$TEMP" -lt 72 ]; then
        CPU_ALERTED=0
    fi

    if [ "$GPU_TEMP" -ge 70 ]; then
        if [ "$GPU_ALERTED" -eq 0 ]; then
            notify_critical "NVIDIA ekran kartının sıcaklığı ${GPU_TEMP}°C oldu, anasını satayım!"
            GPU_ALERTED=1
        fi
    elif [ "$GPU_TEMP" -ge 0 ] && [ "$GPU_TEMP" -lt 67 ]; then
        GPU_ALERTED=0
    fi

    if [ "$AGGRESSIVE_MODE" -eq 1 ]; then
        # Agresif CPU eğrisi: 40°C'de başlar, ara kademelerle 70°C'de maksimum.
        if [ "$TEMP" -lt 40 ]; then TARGET_PWM=80
        elif [ "$TEMP" -lt 45 ]; then TARGET_PWM=95
        elif [ "$TEMP" -lt 50 ]; then TARGET_PWM=120
        elif [ "$TEMP" -lt 55 ]; then TARGET_PWM=150
        elif [ "$TEMP" -lt 60 ]; then TARGET_PWM=185
        elif [ "$TEMP" -lt 65 ]; then TARGET_PWM=220
        elif [ "$TEMP" -lt 70 ]; then TARGET_PWM=240
        else TARGET_PWM=255
        fi

        # Agresif NVIDIA eğrisi: 40°C'de başlar, 55°C'de belirgin hızlanır,
        # ara kademelerle 65°C'de maksimuma çıkar.
        if [ "$GPU_TEMP" -lt 0 ]; then GPU_PWM=0
        elif [ "$GPU_TEMP" -lt 40 ]; then GPU_PWM=80
        elif [ "$GPU_TEMP" -lt 45 ]; then GPU_PWM=90
        elif [ "$GPU_TEMP" -lt 50 ]; then GPU_PWM=105
        elif [ "$GPU_TEMP" -lt 55 ]; then GPU_PWM=125
        elif [ "$GPU_TEMP" -lt 58 ]; then GPU_PWM=160
        elif [ "$GPU_TEMP" -lt 61 ]; then GPU_PWM=195
        elif [ "$GPU_TEMP" -lt 63 ]; then GPU_PWM=225
        elif [ "$GPU_TEMP" -lt 65 ]; then GPU_PWM=240
        else GPU_PWM=255
        fi
    else
        # Normal CPU fan eğrisi.
        if [ "$TEMP" -lt 45 ]; then TARGET_PWM=80
        elif [ "$TEMP" -lt 50 ]; then TARGET_PWM=95
        elif [ "$TEMP" -lt 55 ]; then TARGET_PWM=110
        elif [ "$TEMP" -lt 60 ]; then TARGET_PWM=130
        elif [ "$TEMP" -lt 65 ]; then TARGET_PWM=150
        elif [ "$TEMP" -lt 70 ]; then TARGET_PWM=175
        elif [ "$TEMP" -lt 75 ]; then TARGET_PWM=205
        elif [ "$TEMP" -lt 80 ]; then TARGET_PWM=235
        else TARGET_PWM=255
        fi

        # Normal NVIDIA GPU fan eğrisi.
        if [ "$GPU_TEMP" -lt 0 ]; then GPU_PWM=0
        elif [ "$GPU_TEMP" -lt 50 ]; then GPU_PWM=80
        elif [ "$GPU_TEMP" -lt 55 ]; then GPU_PWM=95
        elif [ "$GPU_TEMP" -lt 60 ]; then GPU_PWM=115
        elif [ "$GPU_TEMP" -lt 65 ]; then GPU_PWM=140
        elif [ "$GPU_TEMP" -lt 70 ]; then GPU_PWM=170
        elif [ "$GPU_TEMP" -lt 75 ]; then GPU_PWM=205
        elif [ "$GPU_TEMP" -lt 80 ]; then GPU_PWM=235
        else GPU_PWM=255
        fi
    fi

    # İki sensörün yüksek olan PWM talebini kullan; ortalama alınmaz.
    REQUESTED_PWM="$TARGET_PWM"
    if [ "$GPU_PWM" -gt "$REQUESTED_PWM" ]; then
        REQUESTED_PWM="$GPU_PWM"
    fi

    # Fanı yükseltmeyi hemen yap; düşürmek için talebin 5 okumada (10 sn)
    # düşük kalmasını bekle, sonra her 2 saniyede en fazla 10 PWM azalt.
    if [ -z "$LAST_PWM" ]; then
        TARGET_PWM="$REQUESTED_PWM"
        LOWER_COUNT=0
    elif [ "$REQUESTED_PWM" -gt "$LAST_PWM" ]; then
        TARGET_PWM="$REQUESTED_PWM"
        LOWER_COUNT=0
    elif [ "$REQUESTED_PWM" -lt "$LAST_PWM" ]; then
        LOWER_COUNT=$((LOWER_COUNT + 1))
        if [ "$LOWER_COUNT" -ge "$LOWER_CONFIRMATIONS" ]; then
            TARGET_PWM=$((LAST_PWM - 10))
            if [ "$TARGET_PWM" -lt "$REQUESTED_PWM" ]; then
                TARGET_PWM="$REQUESTED_PWM"
            fi
        else
            TARGET_PWM="$LAST_PWM"
        fi
    else
        TARGET_PWM="$LAST_PWM"
        LOWER_COUNT=0
    fi

    # Sadece değer değiştiğinde PWM yaz
    if [ "$TARGET_PWM" != "$LAST_PWM" ]; then
        echo "$TARGET_PWM" > "$PWM"
        LAST_PWM="$TARGET_PWM"
    fi

    if [ "$GPU_TEMP" -ge 0 ]; then
        STATUS_LINE=$(printf 'Mod: %s | CPU: %2d°C | GPU: %2d°C | Fan: %3d/255 (istek %3d)' \
            "$([ "$AGGRESSIVE_MODE" -eq 1 ] && echo AGRESİF || echo NORMAL)" \
            "$TEMP" "$GPU_TEMP" "$TARGET_PWM" "$REQUESTED_PWM")
    else
        STATUS_LINE=$(printf 'Mod: %s | CPU: %2d°C | GPU: --°C | Fan: %3d/255 (istek %3d)' \
            "$([ "$AGGRESSIVE_MODE" -eq 1 ] && echo AGRESİF || echo NORMAL)" \
            "$TEMP" "$TARGET_PWM" "$REQUESTED_PWM")
    fi

    printf '%s\n' "$STATUS_LINE" > "$STATUS_FILE"
    if [ -t 1 ]; then
        printf '\r\033[K%s' "$STATUS_LINE"
    fi

    sleep 2
done
