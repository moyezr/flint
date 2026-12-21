# Extract only synthetic measurements, never transcripts or full build logs.
function value(field) { return substr(field, index(field, "=") + 1) }
function seconds(field, number) {
    number = value(field)
    if (number !~ /^[0-9]+([.][0-9]+)?([eE][-+]?[0-9]+)?$/ || number + 0 <= 0) invalid = 1
    return number
}
/^Flint benchmark dictionary_sentences=/ { dictionary[value($3)] = seconds($4) }
/^Flint benchmark model=/ { model = value($3); audio = seconds($4); preparation = seconds($5) }
/^Flint benchmark run=/ {
    if (value($3) != runs + 0) invalid = 1
    samples = samples "," seconds($4)
    runs++
}
/^Flint benchmark warm_median=/ { median = seconds($3); maximum = seconds($5); matches = value($7) }
END {
    if (invalid || runs != 10 || model !~ /^[a-zA-Z0-9_.-]+$/ || !audio || !preparation ||
        !median || !maximum || !dictionary[1] || !dictionary[100] || matches !~ /^(10|[0-9])\/10$/) {
        print "Incomplete benchmark, no row recorded." > "/dev/stderr"
        exit 1
    }
    print metadata "," model "," audio "," dictionary[1] "," dictionary[100] "," preparation "," median "," maximum "," substr(matches, 1, length(matches)-3) samples
}
