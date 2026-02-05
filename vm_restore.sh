#!/bin/bash

####################
# DRY RUN
####################
DRY_RUN=0
if [[ "$1" == "--dry-run" ]]; then
  DRY_RUN=1
  echo "[DRY-RUN] Modalità simulazione attiva"
fi

####################
# COLORS
####################
BLUE='\033[0;34m'
RED='\033[0;91m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RESET='\033[0m'
BOLD='\033[1m'

####################
# UTILS
####################
print_separator() {
  read myrows mycols < <(stty size)
  printf "\n"
  for i in $(seq 1 $mycols); do printf "#"; done
  printf "\n"
}

confirm() {
  [[ "$DRY_RUN" == "1" ]] && return 0
  while true; do
    read -r -p "Procedere con il restore? [S/n] " ans
    case $ans in
      [sS][iI]|[sS]|"") return 0 ;;
      [nN][oO]|[nN]) echo "Operazione annullata"; exit 1 ;;
      *) echo "Risposta non valida" ;;
    esac
  done
}

confirm_virsh() {
  [[ "$DRY_RUN" == "1" ]] && return 1
  while true; do
    read -r -p "Registrare la VM in libvirt ora? [S/n] " ans
    case $ans in
      [sS][iI]|[sS]|"") return 0 ;;
      [nN][oO]|[nN]) echo "Registrazione VM saltata"; return 1 ;;
      *) echo "Risposta non valida" ;;
    esac
  done
}

do_cp() {
  if [[ "$DRY_RUN" == "1" ]]; then
    echo "[DRY-RUN] cp $*"
  else
    cp "$@" || exit 1
  fi
}

do_unzstd() {
  if [[ "$DRY_RUN" == "1" ]]; then
    echo "[DRY-RUN] unzstd -c $1 > $2"
  else
    unzstd -c "$1" > "$2" || exit 1
  fi
}

####################
# INPUT
####################
get_informations() {
  print_separator
  echo -e "${BOLD}Restore VM XML-driven (Unraid)${RESET}"
  print_separator

  read -p "Path backup (senza / finale): " PATH_BACKUP_FOLDER
  read -p "Nome VM: " VM_NAME
  read -p "Data backup (es: 20260205_0005): " BACKUP_DATE

  XML_BACKUP="$PATH_BACKUP_FOLDER/$VM_NAME/${BACKUP_DATE}_${VM_NAME}.xml"

  print_separator
  echo "Backup path : $PATH_BACKUP_FOLDER"
  echo "VM name     : $VM_NAME"
  echo "Backup date : $BACKUP_DATE"
  echo "XML backup  : $XML_BACKUP"
  print_separator

  [[ ! -f "$XML_BACKUP" ]] && { echo -e "${RED}XML di backup non trovato${RESET}"; exit 1; }

  confirm
}

##############################
# RESTORE
##############################
restore_backup_new() {

  DEST_DIR="/mnt/user/domains/$VM_NAME"
  [[ "$DRY_RUN" == "1" ]] || mkdir -p "$DEST_DIR"

  echo -e "\n${BOLD}Parsing dischi dall'XML${RESET}"

  DISK_PATHS=$(xmllint --xpath "//disk[@device='disk']/source/@file" "$XML_BACKUP" 2>/dev/null \
    | sed -E 's/ file="([^"]+)"/\n\1/g' | sed '/^$/d')

  [[ -z "$DISK_PATHS" ]] && { echo -e "${RED}Nessun disco trovato nell'XML${RESET}"; exit 1; }

  echo -e "\n${BOLD}Dischi definiti nell'XML:${RESET}"
  echo "$DISK_PATHS"

  echo -e "\n${BOLD}Preview operazioni:${RESET}"

  ACTIONS=()

  for TARGET in $DISK_PATHS; do
    DISK_NAME=$(basename "$TARGET")
    BACKUP_FILE=$(ls "$PATH_BACKUP_FOLDER/$VM_NAME/${BACKUP_DATE}_$DISK_NAME"* 2>/dev/null | head -n1)
    [[ -z "$BACKUP_FILE" ]] && { echo -e "${RED}Backup mancante per $DISK_NAME${RESET}"; exit 1; }

    if [[ "$BACKUP_FILE" == *.zst ]]; then
      echo "unzstd -c $BACKUP_FILE > $DEST_DIR/$DISK_NAME"
      ACTIONS+=("$BACKUP_FILE|$DEST_DIR/$DISK_NAME|zst")
    else
      echo "cp $BACKUP_FILE $DEST_DIR/$DISK_NAME"
      ACTIONS+=("$BACKUP_FILE|$DEST_DIR/$DISK_NAME|raw")
    fi
  done

  print_separator
  confirm
  print_separator

  echo -e "${BOLD}Esecuzione restore dischi${RESET}"

  for A in "${ACTIONS[@]}"; do
    SRC="${A%%|*}"
    REST="${A#*|}"
    DST="${REST%%|*}"
    TYPE="${A##*|}"

    [[ "$TYPE" == "zst" ]] && do_unzstd "$SRC" "$DST" || do_cp "$SRC" "$DST"
  done

  echo -e "\n${BOLD}Restore XML VM${RESET}"
  do_cp "$XML_BACKUP" "/etc/libvirt/qemu/$VM_NAME.xml"

  NVRAM_PATH=$(xmllint --xpath "string(//os/nvram)" "$XML_BACKUP" 2>/dev/null)

  if [[ -n "$NVRAM_PATH" ]]; then
    NVRAM_NAME=$(basename "$NVRAM_PATH")
    VARS_BACKUP="$PATH_BACKUP_FOLDER/$VM_NAME/${BACKUP_DATE}_${NVRAM_NAME}"

    if [[ -f "$VARS_BACKUP" ]]; then
      echo -e "${BOLD}Restore NVRAM EFI${RESET}"
      do_cp "$VARS_BACKUP" "/etc/libvirt/qemu/nvram/$NVRAM_NAME"
    else
      echo -e "${YELLOW}NVRAM EFI richiesto ma non trovato (EFI recovery possible)${RESET}"
    fi
  else
    echo -e "${YELLOW}VM non UEFI${RESET}"
  fi

  echo -e "\n${GREEN}Restore completato con successo${RESET}"

  print_separator

  if confirm_virsh; then
    [[ "$DRY_RUN" == "1" ]] && echo "[DRY-RUN] virsh define/start" || {
      virsh define "/etc/libvirt/qemu/$VM_NAME.xml" 2>/dev/null
      #virsh start "$VM_NAME"
    }
  fi
}

####################
# MAIN
####################
get_informations
restore_backup_new

print_separator
echo -e "${GREEN}RESTORE COMPLETATO.${RESET}"
print_separator