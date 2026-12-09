//! Restores the rows of argument lists, arrays and dictionaries a formatter put one item per line.

use typst::syntax::{SyntaxKind, SyntaxNode};

/// `formatted` (a formatter's output for `original`) with every list `original` laid out in rows of several items,
/// like table cells, written in those rows again.
pub fn keep_line_breaks(original: &str, formatted: &str) -> String {
    let (old, new) = (typst::syntax::parse(original), typst::syntax::parse(formatted));
    if old.diagnosis().errors || new.diagnosis().errors {
        return formatted.into();
    }
    let mut layouts = Vec::new();
    collect(&old, false, &mut layouts);
    if layouts.iter().all(Option::is_none) || count(&new) != layouts.len() {
        return formatted.into();
    }
    let mut renderer = Renderer { text: formatted, layouts: &layouts, next: 0, out: String::with_capacity(formatted.len()) };
    renderer.render(&new, 0, false);
    renderer.out
}

fn is_list(kind: SyntaxKind) -> bool {
    matches!(kind, SyntaxKind::Args | SyntaxKind::Array | SyntaxKind::Dict)
}

/// The items between a list's parentheses with their offsets and whether a line break precedes them; nil when
/// comments sit between them, which the formatter places itself.
fn items(node: &SyntaxNode, offset: usize) -> Option<Vec<(&SyntaxNode, usize, bool)>> {
    let (mut items, mut inside, mut broken, mut at) = (Vec::new(), false, false, offset);
    for child in node.children() {
        let start = at;
        at += child.len();
        match child.kind() {
            SyntaxKind::LeftParen if !inside => inside = true,
            SyntaxKind::RightParen if inside => break,
            _ if !inside => {}
            SyntaxKind::Space => broken |= child.leaf_text().contains('\n'),
            SyntaxKind::Comma | SyntaxKind::Colon => {}
            SyntaxKind::LineComment | SyntaxKind::BlockComment | SyntaxKind::Semicolon => return None,
            _ => items.push((child, start, std::mem::take(&mut broken))),
        }
    }
    Some(items)
}

/// Row lengths of every list in preorder, for lists written in rows with one holding several items.
fn collect(node: &SyntaxNode, math: bool, layouts: &mut Vec<Option<Vec<usize>>>) {
    let math = math || node.kind() == SyntaxKind::Equation;
    if is_list(node.kind()) {
        let rows = items(node, 0).filter(|_| !math).map(|items| {
            let mut rows: Vec<usize> = Vec::new();
            for (i, (_, _, broken)) in items.iter().enumerate() {
                match rows.last_mut() {
                    Some(row) if i > 0 && !broken => *row += 1,
                    _ => rows.push(1),
                }
            }
            rows
        });
        layouts.push(rows.filter(|rows| rows.len() > 1 && rows.iter().any(|&n| n > 1)));
    }
    for child in node.children() {
        collect(child, math, layouts);
    }
}

fn count(node: &SyntaxNode) -> usize {
    usize::from(is_list(node.kind())) + node.children().map(count).sum::<usize>()
}

struct Renderer<'a> {
    text: &'a str,
    layouts: &'a [Option<Vec<usize>>],
    next: usize,
    out: String,
}

impl Renderer<'_> {
    fn render(&mut self, node: &SyntaxNode, offset: usize, math: bool) {
        let math = math || node.kind() == SyntaxKind::Equation;
        if is_list(node.kind()) {
            let rows = self.layouts[self.next].as_deref();
            self.next += 1;
            if let Some(rows) = rows.filter(|_| !math)
                && self.rows(node, offset, rows)
            {
                return;
            }
        }
        if node.children().len() == 0 {
            self.out.push_str(node.leaf_text());
        }
        let mut at = offset;
        for child in node.children() {
            self.render(child, at, math);
            at += child.len();
        }
    }

    /// Writes the list's items in `rows`, one indent deeper than the line it opens on.
    fn rows(&mut self, node: &SyntaxNode, offset: usize, rows: &[usize]) -> bool {
        let Some(items) = items(node, offset) else { return false };
        if items.len() != rows.iter().sum::<usize>() {
            return false;
        }
        let line = self.text[..offset].rfind('\n').map_or(0, |i| i + 1);
        let base: String = self.text[line..].chars().take_while(|c| *c == ' ' || *c == '\t').collect();
        let mut items = items.into_iter();
        let mut closed = None;
        let mut at = offset;
        for child in node.children() {
            let start = at;
            at += child.len();
            match child.kind() {
                SyntaxKind::LeftParen if closed.is_none() => {
                    self.out.push_str("(\n");
                    for &length in rows {
                        self.out.push_str(&base);
                        self.out.push_str("  ");
                        for (i, (item, start, _)) in items.by_ref().take(length).enumerate() {
                            if i > 0 {
                                self.out.push_str(", ");
                            }
                            self.render(item, start, false);
                        }
                        self.out.push_str(",\n");
                    }
                    self.out.push_str(&base);
                    self.out.push(')');
                    closed = Some(false);
                }
                SyntaxKind::RightParen if closed == Some(false) => closed = Some(true),
                _ if closed == Some(true) => self.render(child, start, false),
                _ => {}
            }
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use super::keep_line_breaks;

    const TABLE: &str = r#"#result[
  #data-table(
    header: ([], [$t_1 = 0 "s"$], [$t_1 = 15 "s"$]),
    [$E{s(t_1)}$], [], [],
    [$E{s^2(t_1)}$], [], [],
    [$E{s(0) dot s(t_1)}$], [], [],
  )
]
"#;

    #[test]
    fn keeps_rows_of_cells() {
        // typstyle's output: one argument per line.
        let formatted = r#"#result[
  #data-table(
    header: ([], [$t_1 = 0 "s"$], [$t_1 = 15 "s"$]),
    [$E{s(t_1)}$],
    [],
    [],
    [$E{s^2(t_1)}$],
    [],
    [],
    [$E{s(0) dot s(t_1)}$],
    [],
    [],
  )
]
"#;
        assert_eq!(keep_line_breaks(TABLE, formatted), TABLE);
        assert_eq!(keep_line_breaks(TABLE, TABLE), TABLE);
    }

    #[test]
    fn reindents_rows_and_keeps_trailing_content() {
        let original = "#let m = (1, 2,\n      3, 4)\n#f(a: 1,\n  [x], [y])[body]\n";
        let formatted = "#let m = (\n  1,\n  2,\n  3,\n  4,\n)\n#f(\n  a: 1,\n  [x],\n  [y],\n)[body]\n";
        assert_eq!(keep_line_breaks(original, formatted), "#let m = (\n  1, 2,\n  3, 4,\n)\n#f(\n  a: 1,\n  [x], [y],\n)[body]\n");
    }

    #[test]
    fn nested_rows() {
        let original = "#f(\n  g(1, 2,\n    3, 4), x,\n  y,\n)\n";
        let formatted = "#f(\n  g(\n    1,\n    2,\n    3,\n    4,\n  ),\n  x,\n  y,\n)\n";
        assert_eq!(keep_line_breaks(original, formatted), "#f(\n  g(\n    1, 2,\n    3, 4,\n  ), x,\n  y,\n)\n");
    }

    #[test]
    fn leaves_other_lists_to_the_formatter() {
        let original = "#f(a, b, c)\n#g(\n  a,\n  b,\n)\n#h(a, // why\n  b, c)\n$mat(1, 2;\n  3, 4)$\n";
        let formatted = "#f(a, b, c)\n#g(a, b)\n#h(\n  a, // why\n  b,\n  c,\n)\n$mat(1, 2; 3, 4)$\n";
        assert_eq!(keep_line_breaks(original, formatted), formatted);
    }
}
