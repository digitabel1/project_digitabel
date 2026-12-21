#!/usr/bin/env bash
# Oppsett etter ny installasjon av Fedora COSMIC Spin.
# Kjør som vanlig bruker:  bash oppsett.sh
#   --github        sett opp GitHub (SSH-nøkkel, git-identitet for ~/git_prosjekter) uten å spørre
#   --uten-github   hopp over GitHub uten å spørre
#   --virt          installer virt-manager (virtuelle maskiner) uten å spørre
#   --uten-virt     hopp over virt-manager uten å spørre
#   --nvidia        installer NVIDIA-drivere (RPM Fusion) uten å spørre
#   --uten-nvidia   hopp over NVIDIA-drivere uten å spørre
#                   (spørsmålet kommer bare hvis maskinen har et NVIDIA-kort)
# Uten disse spør scriptet i starten.
# Scriptet ber om sudo-passord når det trengs, og kan trygt kjøres flere ganger.

set -euo pipefail

if [[ $EUID -eq 0 ]]; then
  echo "Kjør scriptet som vanlig bruker, ikke med sudo." >&2
  exit 1
fi

steg() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m    ✓ %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }

# Lag en sikkerhetskopi av en fil før den overskrives (i ~/.local/state/oppsett-backup)
BACKUP_DIR="$HOME/.local/state/oppsett-backup/$(date +%Y%m%d-%H%M%S)"
backup() {
  [[ -e "$1" ]] || return 0
  mkdir -p "$BACKUP_DIR"
  cp -a "$1" "$BACKUP_DIR/$(echo "${1#"$HOME"/}" | tr / _)"
}

FONT_DIR="$HOME/.local/share/fonts"

# Bakgrunnsbilde: last ned fra denne URL-en hvis den er satt,
# ellers brukes bakgrunn.png i samme mappe som scriptet.
# Nextcloud-serveren som skal fylles inn når kontoen settes opp første gang
NEXTCLOUD_URL="https://nc.digitabel.org"
NEXTCLOUD_NY_KONTO=nei

BAKGRUNN_URL="https://raw.githubusercontent.com/digitabel1/project_digitabel/main/wp2471726.jpg"
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# ---------------------------------------------------------------------------
# Valg i starten, så resten kan gå uten tilsyn
# ---------------------------------------------------------------------------
GITHUB=""
VIRT=""
NVIDIA=""
for arg in "$@"; do
  case "$arg" in
    --github)      GITHUB=ja ;;
    --uten-github) GITHUB=nei ;;
    --virt)        VIRT=ja ;;
    --uten-virt)   VIRT=nei ;;
    --nvidia)      NVIDIA=ja ;;
    --uten-nvidia) NVIDIA=nei ;;
    *) echo "Ukjent valg: $arg" >&2; exit 1 ;;
  esac
done
if [[ -z $VIRT ]]; then
  read -rp "Vil du installere virt-manager for virtuelle maskiner? [j/N] " svar
  [[ ${svar,,} == j* ]] && VIRT=ja || VIRT=nei
fi
NVIDIA_KORT=$(lspci 2>/dev/null | grep -iE 'vga|3d|display' | grep -i nvidia || true)
if [[ -z $NVIDIA_KORT ]]; then
  [[ $NVIDIA == ja ]] && echo "Fant ikke noe NVIDIA-kort, hopper over driverne."
  NVIDIA=nei
elif [[ -z $NVIDIA ]]; then
  echo "Fant NVIDIA-kort: ${NVIDIA_KORT#*: }"
  read -rp "Vil du installere NVIDIA-driverne fra RPM Fusion? [J/n] " svar
  [[ ${svar,,} == n* ]] && NVIDIA=nei || NVIDIA=ja
fi
if [[ -z $GITHUB ]]; then
  read -rp "Vil du sette opp GitHub (SSH-nøkkel og ~/git_prosjekter)? [j/N] " svar
  [[ ${svar,,} == j* ]] && GITHUB=ja || GITHUB=nei
fi
if [[ $GITHUB == ja ]]; then
  GIT_NAVN_STD=$(git config --global user.name 2>/dev/null || true)
  GIT_EPOST_STD=$(git config --global user.email 2>/dev/null || true)
  read -rp "Navn til git-commits [${GIT_NAVN_STD}]: " GIT_NAVN
  read -rp "E-post til git-commits (den du bruker på GitHub) [${GIT_EPOST_STD}]: " GIT_EPOST
  GIT_NAVN=${GIT_NAVN:-$GIT_NAVN_STD}
  GIT_EPOST=${GIT_EPOST:-$GIT_EPOST_STD}
fi

# Be om sudo én gang i starten og hold det i live mens scriptet kjører
sudo -v
while true; do sudo -n true; sleep 50; kill -0 "$$" || exit; done 2>/dev/null &

# ---------------------------------------------------------------------------
# COSMIC: installer skrivebordet hvis det mangler (f.eks. på Fedora Workstation),
# og gjør cosmic-greeter til innloggingsskjerm.
# ---------------------------------------------------------------------------
COSMIC_NYINSTALLERT=nei

installer_cosmic() {
  steg "Sjekker at COSMIC er installert"
  if rpm -q cosmic-session cosmic-greeter &>/dev/null; then
    ok "COSMIC er allerede installert"
  else
    sudo dnf install -y @cosmic-desktop-environment
    rpm -q cosmic-greeter &>/dev/null || sudo dnf install -y cosmic-greeter
    COSMIC_NYINSTALLERT=ja
    ok "COSMIC installert"
  fi

  local dm
  dm=$(basename "$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null)" 2>/dev/null || true)
  if [[ $dm == cosmic-greeter.service ]]; then
    ok "cosmic-greeter er allerede innloggingsskjerm"
  else
    # --force bytter ut den gamle (f.eks. gdm); den nye tas i bruk ved omstart
    sudo systemctl enable --force cosmic-greeter.service
    COSMIC_NYINSTALLERT=ja
    ok "cosmic-greeter er satt som innloggingsskjerm (byttet fra ${dm:-ingen})"
  fi
}

# ---------------------------------------------------------------------------
# RPM Fusion (free + nonfree) og full ffmpeg (trengs bl.a. for OBS-kodeker)
# ---------------------------------------------------------------------------
aktiver_rpmfusion() {
  steg "Aktiverer RPM Fusion"
  if rpm -q rpmfusion-free-release rpmfusion-nonfree-release &>/dev/null; then
    ok "RPM Fusion er allerede aktivert"
  else
    local v; v=$(rpm -E %fedora)
    sudo dnf install -y \
      "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$v.noarch.rpm" \
      "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$v.noarch.rpm"
    ok "RPM Fusion aktivert"
  fi
  sudo dnf config-manager setopt fedora-cisco-openh264.enabled=1 || true
  if rpm -q ffmpeg-free &>/dev/null; then
    sudo dnf swap -y ffmpeg-free ffmpeg --allowerasing
    ok "Byttet ffmpeg-free med full ffmpeg"
  fi
}

# ---------------------------------------------------------------------------
# NVIDIA-drivere fra RPM Fusion (akmod-nvidia), med Secure Boot-støtte.
# Med Secure Boot på lages en egen nøkkel som modulen signeres med. Den må
# godkjennes (Enroll MOK) i et blått skjermbilde ved neste omstart.
# Støtter kort fra ca. 2017 og nyere (GTX 16/RTX); eldre kort trenger legacy-driver.
# ---------------------------------------------------------------------------
NVIDIA_MOK=nei

installer_nvidia() {
  steg "Installerer NVIDIA-drivere"
  sudo dnf install -y akmods kmodtool mokutil openssl

  if grep -qi 'SecureBoot enabled' <<<"$(mokutil --sb-state 2>/dev/null || true)"; then
    local nokkel=/etc/pki/akmods/certs/public_key.der
    [[ -f $nokkel ]] || sudo kmodgenca -a
    if grep -qi 'already enrolled' <<<"$(sudo mokutil --test-key "$nokkel" 2>&1 || true)"; then
      ok "Secure Boot-nøkkelen er allerede godkjent"
    else
      info "Secure Boot er på. Velg et enkelt engangspassord; du trenger det ved omstart."
      sudo mokutil --import "$nokkel"
      NVIDIA_MOK=ja
    fi
  fi

  sudo dnf install -y akmod-nvidia xorg-x11-drv-nvidia-cuda libva-nvidia-driver
  info "Bygger kjernemodulen, det kan ta noen minutter …"
  sudo akmods --force
  sudo dracut --force
  if modinfo -F version nvidia &>/dev/null; then
    ok "NVIDIA-driver $(modinfo -F version nvidia) er bygget"
  else
    info "Modulen er ikke ferdig ennå. Sjekk med: modinfo -F version nvidia"
  fi
}

# ---------------------------------------------------------------------------
# Helium browser (offisiell COPR fra imput)
# ---------------------------------------------------------------------------
installer_helium() {
  steg "Installerer Helium browser"
  if rpm -q helium-bin &>/dev/null; then
    ok "Helium er allerede installert"
    return
  fi
  sudo dnf install -y dnf5-plugins
  sudo dnf copr enable -y imput/helium
  sudo dnf install -y helium-bin
  ok "Helium installert"
}

# ---------------------------------------------------------------------------
# Bitwarden-utvidelsen i Helium (og Chromium) via Chromium-policy.
# Helium leser samme policymappe som Chromium, og sender Chrome Web Store-
# nedlastinger gjennom sin egen proxy. "normal_installed" betyr at utvidelsen
# installeres automatisk og kan slås av, men ikke avinstalleres.
# ---------------------------------------------------------------------------
installer_bitwarden_utvidelse() {
  steg "Legger Bitwarden-utvidelsen inn i Helium og Chromium"
  local fil=/etc/chromium/policies/managed/bitwarden.json
  sudo mkdir -p "$(dirname "$fil")"
  sudo tee "$fil" >/dev/null <<'POLICY'
{
  "ExtensionSettings": {
    "nngceckbapebfimnlniiiahkandclblb": {
      "installation_mode": "normal_installed",
      "update_url": "https://clients2.google.com/service/update2/crx"
    }
  }
}
POLICY
  ok "Bitwarden installeres neste gang Helium/Chromium starter"
}

# ---------------------------------------------------------------------------
# Chromium (fra Fedora) som vanlig Chromium-nettleser for utvikling og testing
# ---------------------------------------------------------------------------
installer_chromium() {
  steg "Installerer Chromium"
  if rpm -q chromium &>/dev/null; then
    ok "Chromium er allerede installert"
  else
    sudo dnf install -y chromium
    ok "Chromium installert"
  fi
}

# ---------------------------------------------------------------------------
# Fonter: JetBrains Mono Nerd Font og Ubuntu (+ Ubuntu Mono)
# ---------------------------------------------------------------------------
installer_fonter() {
  steg "Installerer fonter"
  mkdir -p "$FONT_DIR"

  if grep -qF "JetBrainsMono Nerd Font" <<<"$(fc-list : family)"; then
    ok "JetBrains Mono Nerd Font er allerede installert"
  else
    curl -fL --progress-bar -o "$TMP/JetBrainsMono.tar.xz" \
      https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz
    mkdir -p "$FONT_DIR/JetBrainsMonoNerd"
    tar -xJf "$TMP/JetBrainsMono.tar.xz" -C "$FONT_DIR/JetBrainsMonoNerd" --wildcards '*.ttf'
    ok "JetBrains Mono Nerd Font installert"
  fi

  if [[ -f "$FONT_DIR/Ubuntu/Ubuntu-Regular.ttf" && -f "$FONT_DIR/Ubuntu/UbuntuMono-Regular.ttf" ]]; then
    ok "Ubuntu-fontene er allerede installert"
  else
    local base=https://raw.githubusercontent.com/google/fonts/main/ufl f
    mkdir -p "$FONT_DIR/Ubuntu"
    for f in Regular Italic Light LightItalic Medium MediumItalic Bold BoldItalic; do
      curl -fsSL -o "$FONT_DIR/Ubuntu/Ubuntu-$f.ttf" "$base/ubuntu/Ubuntu-$f.ttf"
    done
    for f in Regular Italic Bold BoldItalic; do
      curl -fsSL -o "$FONT_DIR/Ubuntu/UbuntuMono-$f.ttf" "$base/ubuntumono/UbuntuMono-$f.ttf"
    done
    ok "Ubuntu og Ubuntu Mono installert"
  fi

  fc-cache -f "$FONT_DIR"
}

# ---------------------------------------------------------------------------
# Kitty: 0.9 gjennomsiktighet, fontstørrelse 15, JetBrains Mono Nerd Font
# ---------------------------------------------------------------------------
installer_kitty() {
  steg "Installerer og setter opp kitty"
  rpm -q kitty &>/dev/null || sudo dnf install -y kitty
  local conf="$HOME/.config/kitty/kitty.conf"
  mkdir -p "$(dirname "$conf")"
  backup "$conf"
  cat > "$conf" <<'KITTY'
font_family      JetBrainsMono Nerd Font
font_size        15
background_opacity 0.9

# Digitabel-farger (digitabel.org/palett). Rød, lysegrønn og blå
# finnes ikke i paletten, så de er lagt til i samme stil.
foreground            #f2ece2
background            #10121D
selection_foreground  #faf7f2
selection_background  #152b44
url_color             #ff8e00
cursor                #ff8e00
cursor_text_color     background
# svart: midnatt / gråblå
color0  #112337
color8  #5c6b7a
# rød (lagt til)
color1  #f2545b
color9  #ff7b72
# grønn: grønn / lysere grønn
color2  #2e9e4f
color10 #4cc26e
# gul: fersken
color3  #ffd6a5
color11 #ffe6c7
# blå (lagt til, lysere variant av blå) / lys blå
color4  #5b9bd5
color12 #dbe6f1
# magenta: oransje (aksentfargen)
color5  #ff8e00
color13 #ffad4d
# cyan: dis / lys blå
color6  #9ca9b6
color14 #dbe6f1
# hvit: sand / nesten-hvit
color7  #f2ece2
color15 #faf7f2
# faner og rammer
active_tab_foreground   #0d1b2a
active_tab_background   #ff8e00
inactive_tab_foreground #9ca9b6
inactive_tab_background #152b44
active_border_color     #ff8e00
inactive_border_color   #5c6b7a
mark1_foreground #0d1b2a
mark1_background #ff8e00
KITTY
  ok "kitty installert og konfigurert ($conf)"
}

# ---------------------------------------------------------------------------
# Starship-prompt i bash med presetet Gruvbox Rainbow
# (trenger en Nerd Font i terminalen, det har kitty fra steget over)
# ---------------------------------------------------------------------------
installer_starship() {
  steg "Installerer Starship med Gruvbox Rainbow"
  if ! command -v starship &>/dev/null; then
    # Fedora 45 har ingen starship-pakke, så vi bruker den offisielle binærfila fra GitHub
    if ! sudo dnf install -y starship 2>/dev/null; then
      local arch fil url
      arch=$(uname -m)
      fil="starship-$arch-unknown-linux-musl.tar.gz"
      url="https://github.com/starship/starship/releases/latest/download/$fil"
      info "Ingen dnf-pakke, laster ned $fil fra GitHub"
      curl -fsSL -o "$TMP/$fil" "$url"
      curl -fsSL -o "$TMP/$fil.sha256" "$url.sha256"
      echo "$(cat "$TMP/$fil.sha256")  $TMP/$fil" | sha256sum -c --quiet
      tar -xzf "$TMP/$fil" -C "$TMP" starship
      sudo install -m 755 "$TMP/starship" /usr/local/bin/starship
    fi
  fi
  local conf="$HOME/.config/starship.toml"
  mkdir -p "$(dirname "$conf")"
  backup "$conf"
  rm -f "$conf"   # starship nekter å overskrive en eksisterende fil
  starship preset gruvbox-rainbow -o "$conf"
  # Samme oppsett som Gruvbox Rainbow, men med Digitabel-farger (digitabel.org/palett).
  # Navnene på fargene beholdes fra presetet, så color_aqua er f.eks. Digitabel-grønn.
  # Mørk tekst (nesten-svart) på lyse felt: oransje, fersken, grønn, lys blå, dis, sand.
  sed -i "s/^palette = 'gruvbox_dark'/palette = 'digitabel'/; s/#83a598/color_fg0/g" "$conf"
  cat >> "$conf" <<'PALETT'

[palettes.digitabel]
color_fg0 = '#0d1b2a'
color_orange = '#ff8e00'
color_yellow = '#ffd6a5'
color_aqua = '#2e9e4f'
color_blue = '#dbe6f1'
color_bg3 = '#9ca9b6'
color_bg1 = '#f2ece2'
color_green = '#2e9e4f'
color_red = '#f2545b'
color_purple = '#ff8e00'
PALETT
  if ! grep -q 'starship init bash' "$HOME/.bashrc" 2>/dev/null; then
    # shellcheck disable=SC2016  # skal stå uutvidet i .bashrc
    printf '\n# Starship-prompt\neval "$(starship init bash)"\n' >> "$HOME/.bashrc"
  fi
  ok "Starship er satt opp (åpne en ny terminal for å se det)"
}

# ---------------------------------------------------------------------------
# Yazi filutforsker (COPR lihaohong/yazi, som anbefales i Yazis dokumentasjon)
# Tar med anbefalte tillegg for forhåndsvisning og søk.
# "y" i bash starter yazi og blir stående i mappa du avslutter i.
# ---------------------------------------------------------------------------
installer_yazi() {
  steg "Installerer yazi"
  if ! rpm -q yazi &>/dev/null; then
    sudo dnf copr enable -y lihaohong/yazi
    sudo dnf install -y yazi
  fi
  sudo dnf install -y fd-find ripgrep fzf zoxide jq poppler-utils ImageMagick wl-clipboard
  if ! grep -q 'yazi-cwd' "$HOME/.bashrc" 2>/dev/null; then
    cat >> "$HOME/.bashrc" <<'YAZI'

# Yazi: "y" starter yazi og cd-er til mappa du avslutter i
function y() {
  local tmp cwd
  tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
  yazi "$@" --cwd-file="$tmp"
  IFS= read -r -d '' cwd < "$tmp"
  [ -n "$cwd" ] && [ "$cwd" != "$PWD" ] && builtin cd -- "$cwd"
  rm -f -- "$tmp"
}
YAZI
  fi
  ok "yazi installert (start med y)"
}

# ---------------------------------------------------------------------------
# Autofullføring i bash
#   - bash-completion: Tab fullfører argumenter for dnf, git, systemctl osv.
#   - ~/.inputrc: Tab blar gjennom forslagene, store/små bokstaver likegyldig,
#     pil opp/ned søker i historikken etter det du har begynt å skrive
#   - fzf: Ctrl+R søker i historikken, Ctrl+T finner filer, Alt+C bytter mappe,
#     og ** + Tab gir fuzzy-fullføring (f.eks. vim **<Tab>)
# ---------------------------------------------------------------------------
sett_opp_bash_fullforing() {
  steg "Setter opp autofullføring i bash"
  rpm -q bash-completion fzf &>/dev/null || sudo dnf install -y bash-completion fzf

  local conf="$HOME/.inputrc"
  backup "$conf"
  cat > "$conf" <<'INPUTRC'
$include /etc/inputrc

# Fullføring
set completion-ignore-case on
set completion-map-case on
set show-all-if-ambiguous on
set menu-complete-display-prefix on
set colored-stats on
set colored-completion-prefix on
set visible-stats on
set mark-symlinked-directories on
"\t": menu-complete
"\e[Z": menu-complete-backward

# Pil opp/ned søker i historikken etter det som allerede står på linja
"\e[A": history-search-backward
"\e[B": history-search-forward
INPUTRC

  # ble.sh: grå forslag fra historikken mens du skriver (pil høyre godtar),
  # og fargelegging av kommandoer. Installeres i ~/.local/share/blesh.
  if [[ ! -f "$HOME/.local/share/blesh/ble.sh" ]]; then
    rpm -q make gawk &>/dev/null || sudo dnf install -y make gawk
    curl -fsSL -o "$TMP/ble.tar.xz" \
      https://github.com/akinomyoga/ble.sh/releases/download/nightly/ble-nightly.tar.xz
    mkdir -p "$TMP/ble"
    tar -xJf "$TMP/ble.tar.xz" -C "$TMP/ble" --strip-components=1
    bash "$TMP/ble/ble.sh" --install "$HOME/.local/share"
  fi
  # ble.sh må lastes først i .bashrc og kobles til helt til slutt
  if ! grep -q 'blesh/ble.sh' "$HOME/.bashrc" 2>/dev/null; then
    sed -i '1i [[ $- == *i* ]] \&\& source -- ~/.local/share/blesh/ble.sh --attach=none' "$HOME/.bashrc"
  fi

  if ! grep -q 'fzf --bash' "$HOME/.bashrc" 2>/dev/null; then
    cat >> "$HOME/.bashrc" <<'FZF'

# fzf: Ctrl+R historikk, Ctrl+T filer, Alt+C mapper, ** + Tab
if [[ ${BLE_VERSION-} ]]; then
  ble-import -d integration/fzf-completion
  ble-import -d integration/fzf-key-bindings
else
  eval "$(fzf --bash)"
fi

# Større og delt historikk
HISTSIZE=10000
HISTFILESIZE=20000
HISTCONTROL=ignoreboth:erasedups
shopt -s histappend
FZF
  fi
  sed -i '/ble-attach/d; /ble.sh kobles til til slutt/d' "$HOME/.bashrc"
  # shellcheck disable=SC2016  # skal stå uutvidet i .bashrc
  printf '\n# ble.sh kobles til til slutt\n[[ ! ${BLE_VERSION-} ]] || ble-attach\n' >> "$HOME/.bashrc"
  ok "Autofullføring er satt opp (åpne en ny terminal)"
}

# ---------------------------------------------------------------------------
# Vim med eget Digitabel-fargetema, linjenummer og plugins for Markdown og Python
# Plugins legges i Vims innebygde pakkesystem (~/.vim/pack/plugins/start),
# så det trengs ingen egen plugin-manager. Kjør scriptet igjen for å oppdatere.
# ---------------------------------------------------------------------------
installer_vim() {
  steg "Installerer og setter opp vim"
  rpm -q vim-enhanced git &>/dev/null || sudo dnf install -y vim-enhanced git

  local pack="$HOME/.vim/pack/plugins/start" repo navn
  mkdir -p "$pack"
  for repo in \
    preservim/vim-markdown \
    godlygeek/tabular \
    vim-python/python-syntax \
    Vimjas/vim-python-pep8-indent; do
    navn=${repo#*/}
    if [[ -d "$pack/$navn/.git" ]]; then
      git -C "$pack/$navn" pull -q --ff-only || true
    else
      git clone -q --depth 1 "https://github.com/$repo.git" "$pack/$navn"
    fi
  done
  vim -u NONE -c "helptags ALL" -c q &>/dev/null || true

  local conf="$HOME/.vimrc"
  backup "$conf"
  cat > "$conf" <<'VIMRC'
set nocompatible
filetype plugin indent on
syntax enable

" Utseende
set termguicolors
colorscheme digitabel
set number            " linjenummer
set cursorline
set showmatch
set laststatus=2
set scrolloff=5

" Søk og redigering
set incsearch hlsearch ignorecase smartcase
set backspace=indent,eol,start
set mouse=a
set encoding=utf-8

" Python: 4 mellomrom, PEP 8
let g:python_highlight_all = 1
autocmd FileType python setlocal tabstop=4 shiftwidth=4 softtabstop=4 expandtab colorcolumn=89

" Markdown
let g:vim_markdown_folding_disabled = 1
let g:vim_markdown_frontmatter = 1
autocmd FileType markdown setlocal wrap linebreak
VIMRC
  # Fargetema laget fra digitabel.org/palett (bakgrunn som i kitty)
  mkdir -p "$HOME/.vim/colors"
  cat > "$HOME/.vim/colors/digitabel.vim" <<'VIMFARGER'
" Digitabel – fargetema basert på digitabel.org/palett
set background=dark
hi clear
if exists('syntax_on') | syntax reset | endif
let g:colors_name = 'digitabel'

let s:bg     = '#10121D'  " kitty-bakgrunn
let s:bg2    = '#112337'  " midnatt
let s:sel    = '#152b44'  " nattblå
let s:fg     = '#f2ece2'  " sand
let s:hvit   = '#faf7f2'  " nesten-hvit
let s:svart  = '#0d1b2a'  " nesten-svart
let s:dempet = '#7a8592'
let s:graa   = '#5c6b7a'  " gråblå
let s:dis    = '#9ca9b6'
let s:lysbla = '#dbe6f1'
let s:bla    = '#5b9bd5'  " lagt til, lysere blå
let s:oransje= '#ff8e00'
let s:fersken= '#ffd6a5'
let s:gronn  = '#4cc26e'  " lysere grønn for lesbarhet
let s:rod    = '#f2545b'  " lagt til

function! s:hi(gruppe, fg, bg, ...) abort
  let l:stil = a:0 ? a:1 : 'NONE'
  exe 'hi' a:gruppe 'guifg=' . a:fg 'guibg=' . a:bg 'gui=' . l:stil 'cterm=' . l:stil
endfunction

" Grensesnitt
call s:hi('Normal',       s:fg,      s:bg)
call s:hi('LineNr',       s:graa,    'NONE')
call s:hi('CursorLineNr', s:oransje, s:bg2, 'bold')
call s:hi('CursorLine',   'NONE',    s:bg2)
call s:hi('ColorColumn',  'NONE',    s:bg2)
call s:hi('SignColumn',   s:graa,    s:bg)
call s:hi('Visual',       'NONE',    s:sel)
call s:hi('Search',       s:svart,   s:fersken)
call s:hi('IncSearch',    s:svart,   s:oransje, 'bold')
call s:hi('CurSearch',    s:svart,   s:oransje, 'bold')
call s:hi('MatchParen',   s:oransje, 'NONE', 'bold,underline')
call s:hi('StatusLine',   s:fg,      s:sel, 'bold')
call s:hi('StatusLineNC', s:dis,     s:bg2)
call s:hi('VertSplit',    s:sel,     s:bg)
call s:hi('TabLine',      s:dis,     s:bg2)
call s:hi('TabLineSel',   s:svart,   s:oransje, 'bold')
call s:hi('TabLineFill',  'NONE',    s:bg2)
call s:hi('Pmenu',        s:fg,      s:bg2)
call s:hi('PmenuSel',     s:svart,   s:oransje, 'bold')
call s:hi('PmenuSbar',    'NONE',    s:sel)
call s:hi('PmenuThumb',   'NONE',    s:dis)
call s:hi('WildMenu',     s:svart,   s:oransje)
call s:hi('Folded',       s:dis,     s:bg2)
call s:hi('FoldColumn',   s:graa,    s:bg)
call s:hi('NonText',      s:graa,    'NONE')
call s:hi('SpecialKey',   s:graa,    'NONE')
call s:hi('EndOfBuffer',  s:bg2,     'NONE')
call s:hi('Directory',    s:bla,     'NONE', 'bold')
call s:hi('Title',        s:oransje, 'NONE', 'bold')
call s:hi('ErrorMsg',     s:hvit,    s:rod, 'bold')
call s:hi('WarningMsg',   s:fersken, 'NONE', 'bold')
call s:hi('ModeMsg',      s:oransje, 'NONE', 'bold')
call s:hi('MoreMsg',      s:gronn,   'NONE')
call s:hi('Question',     s:gronn,   'NONE')
call s:hi('DiffAdd',      s:gronn,   s:bg2)
call s:hi('DiffChange',   s:fersken, s:bg2)
call s:hi('DiffDelete',   s:rod,     s:bg2)
call s:hi('DiffText',     s:svart,   s:fersken, 'bold')
call s:hi('SpellBad',     'NONE',    'NONE', 'undercurl')
exe 'hi SpellBad guisp=' . s:rod
call s:hi('SpellCap',     'NONE',    'NONE', 'undercurl')
exe 'hi SpellCap guisp=' . s:bla

" Syntaks
call s:hi('Comment',      s:dempet,  'NONE', 'italic')
call s:hi('Constant',     s:fersken, 'NONE')
call s:hi('String',       s:gronn,   'NONE')
call s:hi('Character',    s:gronn,   'NONE')
call s:hi('Number',       s:fersken, 'NONE')
call s:hi('Boolean',      s:fersken, 'NONE', 'bold')
call s:hi('Float',        s:fersken, 'NONE')
call s:hi('Identifier',   s:lysbla,  'NONE')
call s:hi('Function',     s:bla,     'NONE', 'bold')
call s:hi('Statement',    s:oransje, 'NONE')
call s:hi('Keyword',      s:oransje, 'NONE', 'bold')
call s:hi('Conditional',  s:oransje, 'NONE', 'bold')
call s:hi('Repeat',       s:oransje, 'NONE', 'bold')
call s:hi('Exception',    s:rod,     'NONE', 'bold')
call s:hi('Operator',     s:dis,     'NONE')
call s:hi('PreProc',      s:bla,     'NONE')
call s:hi('Include',      s:oransje, 'NONE')
call s:hi('Type',         s:fersken, 'NONE', 'italic')
call s:hi('Special',      s:fersken, 'NONE')
call s:hi('Delimiter',    s:dis,     'NONE')
call s:hi('Underlined',   s:bla,     'NONE', 'underline')
call s:hi('Error',        s:hvit,    s:rod)
call s:hi('Todo',         s:svart,   s:oransje, 'bold')

" Markdown
hi! link markdownH1 Title
call s:hi('markdownH2',   s:fersken, 'NONE', 'bold')
call s:hi('markdownH3',   s:lysbla,  'NONE', 'bold')
hi! link mkdHeading Title
call s:hi('mkdCode',      s:gronn,   'NONE')
call s:hi('mkdLink',      s:bla,     'NONE', 'underline')
call s:hi('mkdURL',       s:dis,     'NONE', 'underline')
call s:hi('htmlBold',     s:hvit,    'NONE', 'bold')
call s:hi('htmlItalic',   s:fg,      'NONE', 'italic')
VIMFARGER
  ok "vim er satt opp ($conf)"
}

# ---------------------------------------------------------------------------
# VSCodium med utvidelser fra Open VSX
#   Claude Code, Python (Python, debugpy, basedpyright, Ruff),
#   HTML/CSS/JS (HTML CSS Support, Prettier, ESLint, Live Server).
#   Språkstøtte for HTML, CSS og JavaScript er innebygd i VSCodium.
# ---------------------------------------------------------------------------
installer_vscodium() {
  steg "Installerer VSCodium"
  if ! rpm -q codium &>/dev/null; then
    sudo tee /etc/yum.repos.d/vscodium.repo >/dev/null <<'REPO'
[gitlab.com_paulcarroty_vscodium_repo]
name=download.vscodium.com
baseurl=https://paulcarroty.gitlab.io/vscodium-deb-rpm-repo/rpms/
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=https://gitlab.com/paulcarroty/vscodium-deb-rpm-repo/raw/master/pub.gpg
metadata_expire=1h
REPO
    sudo dnf install -y codium
  fi
  ok "VSCodium er installert"

  local installert ext
  installert=$(codium --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]')
  for ext in \
    Anthropic.claude-code \
    ms-python.python \
    ms-python.debugpy \
    detachhead.basedpyright \
    charliermarsh.ruff \
    ecmel.vscode-html-css \
    esbenp.prettier-vscode \
    dbaeumer.vscode-eslint \
    ritwickdey.LiveServer; do
    if grep -qx "${ext,,}" <<<"$installert"; then
      ok "$ext finnes allerede"
    else
      codium --install-extension "$ext" >/dev/null && ok "$ext installert"
    fi
  done
}

# ---------------------------------------------------------------------------
# Gear Lever (Flathub) og AppImages fra Storytold: Wordcraft, Gridcraft, Deckcraft
# Siste versjon hentes fra GitHub og integreres i appmenyen med Gear Lever,
# som også holder dem oppdatert. AppImagene havner i ~/AppImages.
# ---------------------------------------------------------------------------
GEARLEVER=(flatpak run it.mijorus.gearlever)

installer_gearlever() {
  steg "Installerer Gear Lever fra Flathub"
  sudo flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  sudo flatpak remote-modify --enable --no-filter flathub
  if flatpak info it.mijorus.gearlever &>/dev/null; then
    ok "Gear Lever er allerede installert"
  else
    sudo flatpak install -y --noninteractive flathub it.mijorus.gearlever
    ok "Gear Lever installert"
  fi
  if ! grep -q "alias gearlever=" "$HOME/.bashrc" 2>/dev/null; then
    printf '\n# Gear Lever i terminalen\nalias gearlever='"'"'flatpak run it.mijorus.gearlever'"'"'\n' >> "$HOME/.bashrc"
  fi
}

installer_storytold() {
  steg "Installerer Wordcraft, Gridcraft og Deckcraft (AppImage)"
  rpm -q fuse-libs &>/dev/null || sudo dnf install -y fuse-libs
  local arch app tag ver fil url installert
  local dl="$HOME/.cache/oppsett-appimages"
  arch=$(uname -m)
  mkdir -p "$dl"
  installert=$("${GEARLEVER[@]}" --list-installed 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)
  for app in wordcraft gridcraft deckcraft; do
    if grep -q "$app" <<<"$installert"; then
      ok "$app er allerede integrert (Gear Lever oppdaterer den)"
      continue
    fi
    tag=$(curl -fsSI "https://github.com/storytold/$app/releases/latest" \
          | grep -i '^location:' | sed 's|.*/tag/||' | tr -d '\r' || true)
    if [[ -z $tag ]]; then
      info "Fant ingen release for $app, hopper over"
      continue
    fi
    ver=${tag#v}
    fil="$app-$ver-linux-$arch.AppImage"
    url="https://github.com/storytold/$app/releases/download/$tag/$fil"
    if ! curl -fL --progress-bar -o "$dl/$fil" "$url"; then
      info "Kunne ikke laste ned $fil, hopper over"
      continue
    fi
    chmod +x "$dl/$fil"
    if "${GEARLEVER[@]}" --integrate "$dl/$fil" -y --replace; then
      ok "$app $ver integrert"
    else
      info "Gear Lever klarte ikke å integrere $fil"
    fi
  done
  rm -rf "$dl"
}

# ---------------------------------------------------------------------------
# Nextcloud-klienten
# ---------------------------------------------------------------------------
installer_nextcloud() {
  steg "Installerer Nextcloud-klienten"
  if rpm -q nextcloud-client &>/dev/null; then
    ok "Nextcloud er allerede installert"
  else
    sudo dnf install -y nextcloud-client
    ok "Nextcloud installert"
  fi

  # Har du ingen konto ennå, forhåndsutfylles serveren. Selve innloggingen
  # skjer i nettleseren (Nextclouds login flow), så ingen passord i scriptet.
  local cfg="$HOME/.config/Nextcloud/nextcloud.cfg"
  if grep -q '\\url=' "$cfg" 2>/dev/null; then
    ok "Nextcloud-kontoen er allerede satt opp"
  else
    nextcloud --overrideserverurl "$NEXTCLOUD_URL" &>/dev/null || true
    NEXTCLOUD_NY_KONTO=ja
    ok "Serveren $NEXTCLOUD_URL er fylt inn for ny konto"
  fi
}

# ---------------------------------------------------------------------------
# oo7 som nøkkelring (så Nextcloud slutter å spørre om passord)
# gnome-keyring må bort, ellers starter PAM den i stedet for oo7.
# ---------------------------------------------------------------------------
sett_opp_oo7() {
  steg "Setter opp oo7 som nøkkelring"
  if rpm -q gnome-keyring &>/dev/null; then
    info "gnome-keyring fjernes. Se over lista dnf viser før du svarer ja."
    sudo dnf remove gnome-keyring
  fi
  rpm -q oo7-daemon pam_oo7 &>/dev/null || sudo dnf install -y oo7-daemon pam_oo7
  systemctl --user enable --now oo7-daemon.service
  ok "oo7-daemon er aktivert"
  info "Logg ut og inn igjen etterpå, og skriv inn Nextcloud-passordet én gang."
}

# ---------------------------------------------------------------------------
# Riktige tray-ikoner for Nextcloud i COSMIC-panelet
# (Nextcloud ber om state-ok osv., som ikke finnes, så vi lenker til egne ikoner)
# ---------------------------------------------------------------------------
fiks_nextcloud_ikoner() {
  steg "Fikser Nextcloud-ikonene i panelet"
  local d size p n=0
  for d in /usr/share/icons/hicolor/*/apps; do
    [[ -f "$d/Nextcloud_ok.png" ]] || continue
    size=$(basename "$(dirname "$d")")
    mkdir -p "$HOME/.local/share/icons/hicolor/$size/apps"
    for p in ok:ok sync:sync error:error warning:warn pause:warn offline:error information:ok; do
      ln -sf "$d/Nextcloud_${p#*:}.png" "$HOME/.local/share/icons/hicolor/$size/apps/state-${p%%:*}.png"
    done
    n=$((n+1))
  done
  if (( n > 0 )); then
    ok "Lenket ikoner for $n størrelser"
  else
    info "Fant ingen Nextcloud-ikoner i /usr/share/icons/hicolor. Er nextcloud-client installert?"
  fi
}

# ---------------------------------------------------------------------------
# OBS Studio
# ---------------------------------------------------------------------------
installer_obs() {
  steg "Installerer OBS Studio"
  if rpm -q obs-studio &>/dev/null; then
    ok "OBS er allerede installert"
  else
    sudo dnf install -y obs-studio
    ok "OBS installert"
  fi
}

# ---------------------------------------------------------------------------
# virt-manager for virtuelle maskiner (f.eks. for å teste dette scriptet).
# Bruker systemtilkoblingen qemu:///system, slik Fedora anbefaler, og legger
# deg i libvirt-gruppa så du slipper passord (gjelder etter ny innlogging).
# ---------------------------------------------------------------------------
installer_virt_manager() {
  steg "Installerer virt-manager"
  if ! rpm -q virt-manager libvirt-daemon-kvm &>/dev/null; then
    sudo dnf install -y @virtualization
  fi
  if systemctl list-unit-files virtqemud.socket &>/dev/null; then
    sudo systemctl enable --now virtqemud.socket virtnetworkd.socket virtstoraged.socket
  else
    sudo systemctl enable --now libvirtd
  fi
  if ! grep -qw libvirt <<<"$(id -nG "$USER")"; then
    sudo usermod -aG libvirt "$USER"
    info "Du er lagt i libvirt-gruppa (gjelder etter at du logger inn igjen)"
  fi
  # Vis både systemtilkoblingen og brukersesjonen (der Boxes-maskiner ligger)
  local uris="['qemu:///system', 'qemu:///session']"
  gsettings set org.virt-manager.virt-manager.connections uris "$uris" 2>/dev/null || true
  gsettings set org.virt-manager.virt-manager.connections autoconnect "$uris" 2>/dev/null || true
  ok "virt-manager er klar (qemu:///system og qemu:///session)"
}

# ---------------------------------------------------------------------------
# COSMIC-utseende: mørkt tema, helt gjennomsiktig panel, dock som skjules
# automatisk. Verdiene er kopiert fra ~/.config/cosmic på maskinen din (2026-12-20).
# ---------------------------------------------------------------------------
cosmic_sett() {  # cosmic_sett <komponent> <nøkkel> <verdi>
  local dir="$HOME/.config/cosmic/$1/v1"
  # Ikke skriv hvis verdien allerede er riktig (hver skriving får COSMIC til å laste på nytt)
  [[ -f "$dir/$2" && "$(cat "$dir/$2")" == "$3" ]] && return 0
  mkdir -p "$dir"
  backup "$dir/$2"
  printf '%s' "$3" > "$dir/$2"
  COSMIC_ENDRET=ja
}

sett_opp_cosmic_utseende() {
  steg "Setter opp COSMIC-utseende"
  COSMIC_ENDRET=nei
  cosmic_sett com.system76.CosmicTheme.Mode is_dark true
  ok "Mørkt tema er på"

  # Digitabel-oransje (#ff8e00) som aksentfarge og ramme rundt aktivt vindu
  local comp oransje="Some((red: 1.0, green: 0.5568628, blue: 0.0))"
  cosmic_sett com.system76.CosmicTheme.Dark.Builder accent "$oransje"
  cosmic_sett com.system76.CosmicTheme.Dark.Builder window_hint "$oransje"
  cosmic_sett com.system76.CosmicTheme.Dark window_hint "$oransje"
  ok "Oransje vindusramme og aksentfarge"

  # Fonter: Ubuntu i grensesnittet, JetBrains Mono Nerd Font som monospace.
  # Eldre COSMIC leser CosmicTk, nyere leser dem fra temaet, så vi setter begge.
  local ui_font='(family: "Ubuntu", weight: Normal, stretch: Normal, style: Normal)'
  local mono_font='(family: "JetBrainsMono Nerd Font", weight: Normal, stretch: Normal, style: Normal)'
  cosmic_sett com.system76.CosmicTk interface_font "$ui_font"
  cosmic_sett com.system76.CosmicTk monospace_font "$mono_font"
  for comp in com.system76.CosmicTheme.Dark com.system76.CosmicTheme.Dark.Builder; do
    cosmic_sett "$comp" font "$ui_font"
    cosmic_sett "$comp" mono_font "$mono_font"
  done
  ok "Fonter: Ubuntu og JetBrainsMono Nerd Font"

  # Panelet øverst: helt gjennomsiktig, XS, applets slik du har dem
  cosmic_sett com.system76.CosmicPanel.Panel anchor 'Top'
  cosmic_sett com.system76.CosmicPanel.Panel anchor_gap 'false'
  cosmic_sett com.system76.CosmicPanel.Panel autohide 'Never'
  cosmic_sett com.system76.CosmicPanel.Panel autohide_behavior "$(cat <<'RON'
(
    wait_time: 1000,
    transition_time: 200,
    handle_size: 4,
    unhide_delay: 200,
)
RON
)"
  cosmic_sett com.system76.CosmicPanel.Panel autohover_delay_ms 'Some(500)'
  cosmic_sett com.system76.CosmicPanel.Panel background 'ThemeDefault'
  cosmic_sett com.system76.CosmicPanel.Panel border_radius_override 'None'
  cosmic_sett com.system76.CosmicPanel.Panel border_width '0.0'
  cosmic_sett com.system76.CosmicPanel.Panel exclusive_zone 'true'
  cosmic_sett com.system76.CosmicPanel.Panel expand_to_edges 'true'
  cosmic_sett com.system76.CosmicPanel.Panel keep_style_on_maximize 'false'
  cosmic_sett com.system76.CosmicPanel.Panel keyboard_interactivity 'OnDemand'
  cosmic_sett com.system76.CosmicPanel.Panel layer 'Top'
  cosmic_sett com.system76.CosmicPanel.Panel margin '0'
  cosmic_sett com.system76.CosmicPanel.Panel name '"Panel"'
  cosmic_sett com.system76.CosmicPanel.Panel opacity '0.0'
  cosmic_sett com.system76.CosmicPanel.Panel output 'All'
  cosmic_sett com.system76.CosmicPanel.Panel padding_overlap '0.5'
  cosmic_sett com.system76.CosmicPanel.Panel padding_override 'None'
  cosmic_sett com.system76.CosmicPanel.Panel plugins_center "$(cat <<'RON'
Some([
    "com.system76.CosmicAppletTime",
])
RON
)"
  cosmic_sett com.system76.CosmicPanel.Panel plugins_wings "$(cat <<'RON'
Some(([
    "com.system76.CosmicAppletStatusArea",
    "com.system76.CosmicAppletWorkspaces",
], [
    "com.system76.CosmicAppletInputSources",
    "com.system76.CosmicAppletA11y",
    "com.system76.CosmicAppletTiling",
    "com.system76.CosmicAppletAudio",
    "com.system76.CosmicAppletBluetooth",
    "com.system76.CosmicAppletNetwork",
    "com.system76.CosmicAppletBattery",
    "com.system76.CosmicAppletNotifications",
    "com.system76.CosmicAppletPower",
]))
RON
)"
  cosmic_sett com.system76.CosmicPanel.Panel size 'XS'
  cosmic_sett com.system76.CosmicPanel.Panel size_center 'None'
  cosmic_sett com.system76.CosmicPanel.Panel size_wings 'None'
  cosmic_sett com.system76.CosmicPanel.Panel spacing '0'
  ok "Panelet er satt opp (gjennomsiktig, XS)"

  # Docken: skjules automatisk når et vindu overlapper den
  cosmic_sett com.system76.CosmicPanel.Dock autohide 'OnOverlap'
  cosmic_sett com.system76.CosmicPanel.Dock border_radius '8'
  cosmic_sett com.system76.CosmicPanel.Dock exclusive_zone 'false'
  ok "Docken skjules automatisk"

  # Bakgrunnsbilde, likt på alle skjermer og i både mørk og lys modus
  local mappe="$HOME/.local/share/backgrounds" bilde=""
  mkdir -p "$mappe"
  if [[ -n $BAKGRUNN_URL ]] && curl -fsSL -o "$TMP/bakgrunn" "$BAKGRUNN_URL"; then
    bilde="$mappe/bakgrunn.${BAKGRUNN_URL##*.}"
    cp "$TMP/bakgrunn" "$bilde"
  elif [[ -f "$SCRIPT_DIR/bakgrunn.png" ]]; then
    bilde="$mappe/bakgrunn.png"
    cp "$SCRIPT_DIR/bakgrunn.png" "$bilde"
  fi
  if [[ -n $bilde ]]; then
    # Eldre COSMIC leser CosmicBackground, nyere har egne for Dark og Light
    for comp in com.system76.CosmicBackground com.system76.CosmicBackground.Dark com.system76.CosmicBackground.Light; do
      cosmic_sett "$comp" same-on-all true
      cosmic_sett "$comp" all "(
    output: \"all\",
    source: Path(\"$bilde\"),
    filter_by_theme: false,
    rotation_frequency: 300,
    filter_method: Lanczos,
    scaling_mode: Zoom,
    sampling_method: Alphanumeric,
)"
    done
    ok "Bakgrunnsbilde satt ($bilde)"
  else
    info "Fant ikke bakgrunnsbilde (sett BAKGRUNN_URL eller legg bakgrunn.png ved scriptet)"
  fi

  # Panelet laster hver fil på nytt mens vi skriver, og kan da ende opp med to
  # paneler. Vi starter det på nytt én gang til slutt (COSMIC starter det selv).
  if [[ $COSMIC_ENDRET == ja ]] && pgrep -x cosmic-panel >/dev/null; then
    pkill -x cosmic-panel || true
    ok "Startet panelet på nytt"
  fi
}

# ---------------------------------------------------------------------------
# Norsk tastatur på innloggingsskjermen (cosmic-greeter)
# Kjent feil (pop-os/cosmic-epoch#3942): greeteren viser "no", men bruker us,
# fordi den kjører som brukeren cosmic-greeter uten eget xkb_config.
# Vi kopierer ditt oppsett dit, eller skriver norsk hvis du ikke har et.
# ---------------------------------------------------------------------------
fiks_greeter_tastatur() {
  steg "Setter norsk tastatur på innloggingsskjermen"
  local rel=".config/cosmic/com.system76.CosmicComp/v1/xkb_config"
  local min="$HOME/$rel" greeter_hjem
  if [[ ! -s $min ]]; then
    mkdir -p "$(dirname "$min")"
    cat > "$min" <<'XKB'
(
    rules: "",
    model: "pc105",
    layout: "no",
    variant: "",
    options: None,
    repeat_delay: 600,
    repeat_rate: 25,
)
XKB
    info "Fant ikke eget tastaturoppsett, satte norsk for deg også"
  fi
  greeter_hjem=$(getent passwd cosmic-greeter | cut -d: -f6 || true)
  if [[ -z $greeter_hjem ]]; then
    info "Fant ikke brukeren cosmic-greeter, hopper over"
    return
  fi
  sudo install -D -m 644 "$min" "$greeter_hjem/$rel"
  sudo chown -R cosmic-greeter: "$greeter_hjem/.config"
  ok "Innloggingsskjermen bruker samme tastatur som deg"
}

# ---------------------------------------------------------------------------
# Arbeidsområder og touchpad i COSMIC
#   - ingen scrolling fra siste til første arbeidsområde (workspace_wraparound)
#   - naturlig scrolling på touchpad
#   - alle arbeidsområder tiles automatisk
# Eksisterende innstillinger beholdes; bare disse feltene endres.
# ---------------------------------------------------------------------------
ron_endre() {  # ron_endre <fil> <standardinnhold> <python-uttrykk som endrer t>
  python3 -I - "$1" "$2" "$3" <<'PY_RON'
import re, sys, os
fil, standard, endring = sys.argv[1:4]
t = open(fil).read() if os.path.isfile(fil) and open(fil).read().strip() else standard
def sett(t, felt, verdi):
    """Sett felt: verdi i en RON-struct, eller legg det til før siste parentes."""
    if re.search(rf'\b{felt}:', t):
        return re.sub(rf'(\b{felt}:\s*)[^,\n]+', rf'\g<1>{verdi}', t, count=1)
    i = t.rstrip().rfind(')')
    return t[:i].rstrip().rstrip(',') + f',\n    {felt}: {verdi},\n' + t[i:]
exec(endring)
print(t, end='')
PY_RON
}

sett_opp_arbeidsomrader() {
  steg "Setter opp arbeidsområder, tiling og touchpad"
  local comp=com.system76.CosmicComp dir="$HOME/.config/cosmic/com.system76.CosmicComp/v1" ny

  COSMIC_ENDRET=nei
  cosmic_sett $comp autotile true
  cosmic_sett $comp autotile_behavior Global
  ok "Alle arbeidsområder tiles automatisk"

  ny=$(ron_endre "$dir/workspaces" '(
    workspace_mode: OutputBound,
    workspace_layout: Vertical,
)' 't = sett(t, "workspace_wraparound", "false")')
  cosmic_sett $comp workspaces "$ny"
  ok "Ingen scrolling rundt fra siste til første arbeidsområde"

  ny=$(ron_endre "$dir/input_touchpad" '(
    state: Enabled,
    click_method: Some(Clickfinger),
    disable_while_typing: Some(true),
    tap_config: Some((
        enabled: true,
        button_map: Some(LeftRightMiddle),
        drag: true,
        drag_lock: false,
    )),
)' '
if re.search(r"natural_scroll:", t):
    t = sett(t, "natural_scroll", "Some(true)")
elif re.search(r"scroll_config:\s*None", t) or not re.search(r"scroll_config:", t):
    t = re.sub(r"\s*scroll_config:\s*None,?", "", t)
    t = sett(t, "scroll_config", "Some((method: Some(TwoFinger), natural_scroll: Some(true), scroll_button: None, scroll_factor: None))")
')
  cosmic_sett $comp input_touchpad "$ny"
  ok "Naturlig scrolling på touchpad"
}

# ---------------------------------------------------------------------------
# Tastatursnarveier i COSMIC
#   Super+B      -> Helium
#   Super+Return -> kitty
#   Super+Q      -> lukk aktivt vindu
# Lagres i samme fil som Innstillinger > Tastatur > Snarveier bruker.
# ---------------------------------------------------------------------------
sett_opp_snarveier() {
  steg "Setter opp tastatursnarveier"
  local helium
  helium=$(command -v helium-browser || command -v helium || echo helium-browser)
  local fil="$HOME/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1/custom"
  mkdir -p "$(dirname "$fil")"
  backup "$fil"
  cat > "$fil" <<SNARVEIER
{
    (modifiers: [Super], key: "b", description: Some("Helium")): Spawn("$helium"),
    (modifiers: [Super], key: "Return", description: Some("Kitty")): Spawn("kitty"),
    (modifiers: [Super], key: "q"): Close,
}
SNARVEIER
  ok "Snarveier lagret ($fil)"
}

# ---------------------------------------------------------------------------
# GitHub: egen SSH-nøkkel, ~/git_prosjekter og git-identitet som gjelder der
# ---------------------------------------------------------------------------
GITHUB_NOKKEL="$HOME/.ssh/id_ed25519_github"

# shellcheck disable=SC2088  # ~ i meldingene skal vises som det er
sett_opp_github() {
  steg "Setter opp GitHub"
  rpm -q git openssh-clients &>/dev/null || sudo dnf install -y git openssh-clients

  mkdir -p "$HOME/git_prosjekter"
  mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"

  if [[ -f $GITHUB_NOKKEL ]]; then
    ok "SSH-nøkkelen finnes allerede ($GITHUB_NOKKEL)"
  else
    ssh-keygen -t ed25519 -C "${GIT_EPOST:-$USER@$(hostname)}" -f "$GITHUB_NOKKEL" -N ""
    ok "Laget ny SSH-nøkkel ($GITHUB_NOKKEL)"
  fi

  if ! grep -q 'Host github.com' "$HOME/.ssh/config" 2>/dev/null; then
    cat >> "$HOME/.ssh/config" <<SSHCONF

Host github.com
    User git
    IdentityFile $GITHUB_NOKKEL
    IdentitiesOnly yes
    StrictHostKeyChecking accept-new
SSHCONF
    chmod 600 "$HOME/.ssh/config"
  fi
  ok "~/.ssh/config bruker nøkkelen for github.com"

  # Navn og e-post gjelder for alle repoer under ~/git_prosjekter
  if [[ -n ${GIT_NAVN:-} || -n ${GIT_EPOST:-} ]]; then
    [[ -n ${GIT_NAVN:-} ]] && git config -f "$HOME/.gitconfig-github" user.name "$GIT_NAVN"
    [[ -n ${GIT_EPOST:-} ]] && git config -f "$HOME/.gitconfig-github" user.email "$GIT_EPOST"
    git config --global "includeIf.gitdir:~/git_prosjekter/.path" "$HOME/.gitconfig-github"
  fi
  git config --global init.defaultBranch main
  ok "~/git_prosjekter er klar"
}

vis_github_nokkel() {
  printf '\n\033[1;33m==> Registrer denne SSH-nøkkelen på GitHub\033[0m\n'
  info "Gå til https://github.com/settings/ssh/new og lim inn:"
  echo
  cat "$GITHUB_NOKKEL.pub"
  echo
  if command -v wl-copy &>/dev/null && wl-copy < "$GITHUB_NOKKEL.pub" 2>/dev/null; then
    info "(Nøkkelen er også kopiert til utklippstavla.)"
  fi
  info "Test etterpå med:  ssh -T git@github.com"
}

# ---------------------------------------------------------------------------
# Kjør stegene
# ---------------------------------------------------------------------------
installer_cosmic
aktiver_rpmfusion
if [[ $NVIDIA == ja ]]; then installer_nvidia; fi
installer_helium
installer_chromium
installer_bitwarden_utvidelse
installer_fonter
installer_kitty
installer_starship
installer_yazi
sett_opp_bash_fullforing
installer_vim
installer_vscodium
installer_gearlever
installer_storytold
installer_nextcloud
sett_opp_oo7
fiks_nextcloud_ikoner
installer_obs
if [[ $VIRT == ja ]]; then installer_virt_manager; fi
sett_opp_cosmic_utseende
sett_opp_arbeidsomrader
sett_opp_snarveier
fiks_greeter_tastatur
if [[ $GITHUB == ja ]]; then sett_opp_github; fi

steg "Ferdig!"
if [[ $NVIDIA == ja ]]; then
  info "NVIDIA: start maskinen på nytt for å ta i bruk driveren."
fi
if [[ $NVIDIA_MOK == ja ]]; then
  printf '\n\033[1;33m==> Viktig ved neste omstart (Secure Boot)\033[0m\n'
  info "Et blått MOK-skjermbilde dukker opp: velg Enroll MOK -> Continue -> Yes,"
  info "skriv passordet du nettopp valgte, og velg Reboot. Ellers lastes ikke NVIDIA-driveren."
fi
if [[ $COSMIC_NYINSTALLERT == ja ]]; then
  info "COSMIC eller innloggingsskjermen er nettopp satt opp: start maskinen på nytt."
fi
info "Logg ut og inn igjen så oo7, panelet og de nye ikonene tas i bruk."
info "Aksentfargen: åpne Innstillinger > Utseende én gang, så bygges temaet med oransje."
if [[ $NEXTCLOUD_NY_KONTO == ja ]]; then
  info "Nextcloud starter nå: trykk Logg inn, så åpnes $NEXTCLOUD_URL i nettleseren."
  (nextcloud &>/dev/null &)
fi
if [[ $GITHUB == ja ]]; then vis_github_nokkel; fi
