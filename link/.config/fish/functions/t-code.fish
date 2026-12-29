# SPDX-FileCopyrightText: Steven Ward
# SPDX-License-Identifier: MPL-2.0

function t-code --description 'clean and tar ~/code'
    cd || return
    clean code || return
    find code -type f \( -name '*.out' -o -name 'core' -o -name 'core.[[:digit:]]*' \) -delete || return
    t code || return
    command xz --verbose --check=sha256 -9 --extreme --threads=1 code.tar || return
    mv code.tar.xz Downloads/ || return
    cd Downloads/ || return
    printf 'del code.tar.xz && exit\n'
end
