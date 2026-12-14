.pragma library

function cellsIn(line) {
    if (/^(?: {4}|\t)/.test(line))
        return null;
    var cells = [];
    var starts = [];
    var separators = [];
    var start = 0;
    var codeTicks = 0;
    for (var i = 0; i < line.length; ++i) {
        var character = line.charAt(i);
        if (character === "\\") {
            ++i;
        } else if (line.charCodeAt(i) === 96) {
            var count = 1;
            while (line.charCodeAt(i + count) === 96)
                ++count;
            if (codeTicks === 0)
                codeTicks = count;
            else if (codeTicks === count)
                codeTicks = 0;
            i += count - 1;
        } else if (character === "|" && codeTicks === 0) {
            separators.push(i);
            start = appendCell(i);
        }
    }
    if (separators.length === 0)
        return null;
    appendCell(line.length);
    if (line.slice(0, separators[0]).trim().length === 0) {
        cells.shift();
        starts.shift();
    }
    if (line.slice(separators[separators.length - 1] + 1).trim().length === 0) {
        cells.pop();
        starts.pop();
    }
    return cells.length > 0 ? { cells: cells, starts: starts } : null;

    function appendCell(end) {
        var raw = line.slice(start, end);
        var trimmed = raw.trim();
        starts.push(start + (trimmed.length > 0 ? raw.match(/^\s*/)[0].length : Math.min(1, raw.length)));
        cells.push(trimmed);
        return end + 1;
    }
}

function inCode(lines, last) {
    var first = 0;
    if (lines[0] === "---") {
        first = lines.findIndex(function(line, index) { return index > 0 && /^(---|\.\.\.)\s*$/.test(line); });
        if (first < 0 || last <= first)
            return true;
        ++first;
    }
    var open = "";
    for (var i = first; i <= last; ++i) {
        var match = lines[i].match(/^ {0,3}([~\x60])\1{2,}/);
        if (!match)
            continue;
        var marker = match[0].trim();
        if (open.length === 0)
            open = marker;
        else if (open.charAt(0) === marker.charAt(0) && marker.length >= open.length
                 && lines[i].slice(match[0].length).trim().length === 0)
            open = "";
    }
    return open.length > 0;
}

function edit(text, caret, action) {
    var lines = text.split("\n");
    var current = text.slice(0, caret).split("\n").length - 1;
    var currentStart = lineStart(current);
    var column = caret - currentStart;
    if (action !== "insert" && !lines[current].includes("|"))
        return null;
    if (inCode(lines, current))
        return null;
    if (action === "insert") {
        var end = currentStart + lines[current].length;
        var prefix = lines[current].length > 0 ? "\n\n"
            : current > 0 && lines[current - 1].length > 0 ? "\n" : "";
        var sample = "|     |     |\n| --- | --- |\n|     |     |";
        return { start: end, end: end, text: prefix + sample + (current + 1 < lines.length ? "\n" : ""),
                 caret: end + prefix.length + 2 };
    }
    var active = cellsIn(lines[current]);
    if (!active)
        return null;

    var start = current;
    while (start > 0 && cellsIn(lines[start - 1]))
        --start;
    var endLine = current;
    while (endLine + 1 < lines.length && cellsIn(lines[endLine + 1]))
        ++endLine;

    var delimiter = -1;
    var alignment;
    for (var line = start + 1; line <= Math.min(endLine, current + 1); ++line) {
        var separator = cellsIn(lines[line]).cells;
        if (separator.every(function(cell) { return /^:?-{3,}:?$/.test(cell); })
            && cellsIn(lines[line - 1]).cells.length === separator.length) {
            delimiter = line;
            alignment = separator;
            break;
        }
    }
    if (delimiter < 0 || inCode(lines, delimiter - 1))
        return null;

    start = delimiter - 1;
    var count = alignment.length;
    var rows = lines.slice(start, endLine + 1).map(function(row) { return cellsIn(row).cells; });
    if (rows.some(function(row) { return row.length > count; }))
        return null;
    rows.forEach(function(row) {
        while (row.length < count)
            row.push("");
    });

    var rowIndex = current - start;
    var cellIndex = 0;
    while (cellIndex + 1 < active.starts.length && active.starts[cellIndex + 1] <= column)
        ++cellIndex;
    if (action === "next" || action === "previous") {
        var forward = action === "next";
        var target = rowIndex === 1 ? (forward ? 2 : 0) : rowIndex;
        var cell = rowIndex === 1 ? (forward ? 0 : count - 1) : cellIndex + (forward ? 1 : -1);
        if (cell >= count || cell < 0) {
            target += forward ? 1 : -1;
            if (target === 1)
                target += forward ? 1 : -1;
            cell = forward ? 0 : count - 1;
        }
        if (target < 0)
            return null;
        if (target < rows.length) {
            var targetStarts = cellsIn(lines[start + target]).starts;
            var targetStart = lineStart(start + target);
            return { caret: targetStart + (targetStarts[cell] !== undefined
                        ? targetStarts[cell] : lines[start + target].length) };
        }
        rowIndex = target;
        cellIndex = 0;
        rows.push(Array(count).fill(""));
    } else if (action === "row") {
        rowIndex = Math.max(2, rowIndex + 1);
        rows.splice(rowIndex, 0, Array(count).fill(""));
        cellIndex = 0;
    } else if (action === "column") {
        ++count;
        rows.forEach(function(row) { row.push(""); });
        alignment.push("---");
        rowIndex = rowIndex === 1 ? 0 : rowIndex;
        cellIndex = count - 1;
    }

    var indent = lines[start].match(/^ */)[0];
    var widths = alignment.map(function(rule) {
        return 3 + (rule.startsWith(":") ? 1 : 0) + (rule.endsWith(":") ? 1 : 0);
    });
    rows.forEach(function(row, index) {
        if (index !== 1)
            row.forEach(function(value, i) { widths[i] = Math.max(widths[i], value.length); });
    });
    rows[1] = alignment.map(function(rule, index) {
        var left = rule.startsWith(":") ? ":" : "";
        var right = rule.endsWith(":") ? ":" : "";
        return left + "-".repeat(widths[index] - left.length - right.length) + right;
    });
    var formatted = rows.map(function(row) {
        return indent + "| " + row.map(function(value, i) {
            return value + " ".repeat(widths[i] - value.length);
        }).join(" | ") + " |";
    });
    var cursor = lineStart(start) + indent.length + 2;
    for (var beforeRow = 0; beforeRow < rowIndex; ++beforeRow)
        cursor += formatted[beforeRow].length + 1;
    for (var beforeCell = 0; beforeCell < cellIndex; ++beforeCell)
        cursor += widths[beforeCell] + 3;
    return { start: lineStart(start), end: lineStart(endLine) + lines[endLine].length,
             text: formatted.join("\n"), caret: cursor };

    function lineStart(index) {
        var offset = 0;
        for (var row = 0; row < index; ++row)
            offset += lines[row].length + 1;
        return offset;
    }
}
