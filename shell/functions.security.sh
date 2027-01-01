## Usage: age_public <file>
##
## Get age public key
##
##   <file>       Age file (default: ~/.config/fnox/age.txt)
age_public() {
  local age_file  

  age_file=${1:-${XDG_CONFIG_HOME:-$HOME/.config}/fnox/age.txt}
  grep 'public key' "$age_file" | cut -d: -f2 | tr -d '[:space:]'
}

## Usage: age_secret <file>
##
## Get age secret key
##
##   <file>       Age file (default: ~/.config/fnox/age.txt)
age_secret() {
  local age_file  

  age_file=${1:-${XDG_CONFIG_HOME:-$HOME/.config}/fnox/age.txt}
  grep -v '^#' "$age_file" | tr -d '[:space:]'
}
