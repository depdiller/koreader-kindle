show_status() (
    # Six padded lines replace the previous notice, including wrapped text.
    # Limit lines to 32 ASCII characters for the narrower Kindle profiles.
    frame=$(printf '%s\n' "$@" | LC_ALL=C awk '
        {
            while (length($0) > 32) {
                part = substr($0, 1, 32)
                if (match(part, /[\/ ][^\/ ]*$/) && RSTART >= 16)
                    part = substr(part, 1, RSTART)
                lines[++used] = part
                $0 = substr($0, length(part) + 1)
            }
            lines[++used] = $0
        }
        END {
            if (used > 6)
                lines[6] = "... " substr(lines[used], length(lines[used]) > 28 ? length(lines[used]) - 27 : 1)
            for (row = 1; row <= 6; row++)
                print length(lines[row]) ? lines[row] : " "
        }
    ' 2>/dev/null) || frame=$1

    if command -v has_fbink >/dev/null 2>&1 && has_fbink; then
        # The existing helper starts at row -4 minus the supplied offset.
        eips_print_bottom_centered "$frame" 5 >/dev/null 2>&1 || :
    elif command -v eips >/dev/null 2>&1; then
        row=0
        printf '%s\n' "$frame" | while IFS= read -r line; do
            eips 0 "$row" "$(printf '%-32s' "$line")" >/dev/null 2>&1 || :
            row=$((row + 1))
        done
    fi
)

say() {
    printf '%s\n' "$1"
    show_status "$1"
}

stop() {
    if [ "$#" -gt 1 ]; then
        printf '%s: %s\n' "$1" "$2"
        show_status "$1" "$2"
    else
        say "$1"
    fi
    exit 1
}

need() {
    for tool in "$@"; do
        command -v "$tool" >/dev/null 2>&1 || stop "Missing Kindle command: $tool."
    done
}
