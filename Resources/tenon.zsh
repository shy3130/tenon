# SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
# Source in an interactive zsh only. Preserve the user's aliases, functions and PATH.
[[ -o interactive ]] || return 0
(( ! $+functions[_tenon_before_disk_command] )) || return 0
typeset -g _tenon_checker_path="${${(%):-%x}:A:h:h}/Helpers/tenon-check"

# Only used if the checker itself cannot display an error.
function _tenon_check_error {
    emulate -L zsh
    local choice
    choice=$(/usr/bin/defaults read local.shy.DiskAnchor interfaceLanguage 2>/dev/null)
    if [[ $choice != zh-Hans && $choice != en ]]; then
        choice=$(/usr/bin/defaults read -g AppleLanguages 2>/dev/null | /usr/bin/grep -Eo '(zh|en)(-|")' | /usr/bin/head -n 1)
    fi
    if [[ $choice == zh* ]]; then
        print -u2 'Tenon 未能完成检查，已取消命令。请检查安装位置。'
    else
        print -u2 'Tenon could not complete the check. Command cancelled. Check the app location.'
    fi
}

function _tenon_before_disk_command {
    emulate -L zsh
    setopt localoptions pipefail
    local tool=$1 status_code
    shift
    (( $# )) || return 0
    if [[ $tool == diskutil ]]; then
        case ${(L)1} in
            info|list|help|activity|listfilesystems|mount|mountdisk|verifyvolume|verifydisk) return 0 ;;
        esac
    elif [[ $tool == dd ]]; then
        local arg found=0
        for arg do
            [[ $arg == of=/dev/(r|)disk* ]] && found=1
        done
        (( found )) || return 0
    fi
    if [[ ! -x $_tenon_checker_path ]]; then
        _tenon_check_error
        return 1
    fi
    builtin printf '%s\0' "$@" | "$_tenon_checker_path" "$tool"
    status_code=$?
    (( status_code == 0 || status_code == 1 )) || _tenon_check_error
    return $status_code
}

# Define only literal, known command names. No eval or reparsing of user input.
if (( ! $+functions[diskutil] && ! $+aliases[diskutil] )); then
    function diskutil { _tenon_before_disk_command diskutil "$@" && command diskutil "$@" }
fi
if (( ! $+functions[dd] && ! $+aliases[dd] )); then
    function dd { _tenon_before_disk_command dd "$@" && command dd "$@" }
fi
if (( ! $+functions[asr] && ! $+aliases[asr] )); then
    function asr { _tenon_before_disk_command asr "$@" && command asr "$@" }
fi
if (( ! $+functions[gpt] && ! $+aliases[gpt] )); then
    function gpt { _tenon_before_disk_command gpt "$@" && command gpt "$@" }
fi
if (( ! $+functions[newfs_apfs] && ! $+aliases[newfs_apfs] )); then
    function newfs_apfs { _tenon_before_disk_command newfs_apfs "$@" && command newfs_apfs "$@" }
fi
if (( ! $+functions[newfs_hfs] && ! $+aliases[newfs_hfs] )); then
    function newfs_hfs { _tenon_before_disk_command newfs_hfs "$@" && command newfs_hfs "$@" }
fi
if (( ! $+functions[newfs_msdos] && ! $+aliases[newfs_msdos] )); then
    function newfs_msdos { _tenon_before_disk_command newfs_msdos "$@" && command newfs_msdos "$@" }
fi
if (( ! $+functions[newfs_exfat] && ! $+aliases[newfs_exfat] )); then
    function newfs_exfat { _tenon_before_disk_command newfs_exfat "$@" && command newfs_exfat "$@" }
fi
