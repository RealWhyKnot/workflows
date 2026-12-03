from __future__ import annotations

import unittest

from lint.common.tests.test_style_check import RepoCase, lines

SPELL = "spell the name out (GEN-8)"


class RustNameTests(RepoCase):
    def test_single_letter_generic_parameters_are_found(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "pub fn pick<T>(value: T) -> T {",
                "    value",
                "}",
                "pub struct Grid<const N: usize> {",
                "    cells: [u8; N],",
                "}",
                "pub struct View<'a> {",
                "    text: &'a str,",
                "}",
                "pub enum Either<L, Right> {",
                "    Left(L),",
                "    Right(Right),",
                "}",
                "impl<'a> View<'a> {",
                "    pub fn text(&self) -> &'a str {",
                "        self.text",
                "    }",
                "}",
                "pub trait Store<K> {}",
                "pub type Pairs<V> = Vec<V>;",
                "pub fn call<Func>(func: Func) where Func: for<'b> Fn(&'b str) {",
                '    func("text");',
                "}",
            ),
        )
        self.assert_findings(
            [
                f"src/lib.rs:1: single-letter type parameter T; {SPELL}",
                f"src/lib.rs:4: single-letter const parameter N; {SPELL}",
                f"src/lib.rs:7: single-letter lifetime 'a; {SPELL}",
                f"src/lib.rs:10: single-letter type parameter L; {SPELL}",
                f"src/lib.rs:14: single-letter lifetime 'a; {SPELL}",
                f"src/lib.rs:19: single-letter type parameter K; {SPELL}",
                f"src/lib.rs:20: single-letter type parameter V; {SPELL}",
                f"src/lib.rs:21: single-letter lifetime 'b; {SPELL}",
            ]
        )

    def test_single_letter_loop_labels_are_found(self) -> None:
        self.write(
            "src/main.rs",
            lines(
                "fn main() {",
                "    'a: loop {",
                "        break 'a;",
                "    }",
                "    'outer: for _ in 0..2 {",
                "        break 'outer;",
                "    }",
                "    let total = 'b: {",
                "        break 'b 1;",
                "    };",
                "    drop(total);",
                "}",
            ),
        )
        self.assert_findings(
            [
                f"src/main.rs:2: single-letter loop label 'a; {SPELL}",
                f"src/main.rs:8: single-letter loop label 'b; {SPELL}",
            ]
        )

    def test_single_letter_names_in_macro_rules_are_found(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "macro_rules! define {",
                "    ($name:ident, $t:ty, $x:expr) => {",
                "        pub fn $name<T>(value: $t) -> $t {",
                "            drop($x);",
                "            value",
                "        }",
                "    };",
                "}",
            ),
        )
        self.assert_findings(
            [
                f"src/lib.rs:2: single-letter macro metavariable $t; {SPELL}",
                f"src/lib.rs:2: single-letter macro metavariable $x; {SPELL}",
                f"src/lib.rs:3: single-letter type parameter T; {SPELL}",
            ]
        )

    def test_qualified_trait_path_does_not_duplicate_type_parameter_and_hrtb_still_flags(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "pub trait Other {",
                "    type Assoc;",
                "}",
                "pub trait Trait {}",
                "impl<T> Trait for <T as Other>::Assoc where T: Other {}",
                "pub fn accept<Func>(func: Func) where Func: for<'a> Fn(&'a str) {",
                '    func("text");',
                "}",
            ),
        )
        self.assert_findings(
            [
                f"src/lib.rs:5: single-letter type parameter T; {SPELL}",
                f"src/lib.rs:6: single-letter lifetime 'a; {SPELL}",
            ]
        )

    def test_single_letter_let_bindings_in_macro_rules_are_found(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "macro_rules! expand {",
                "    ($x:expr) => {",
                "        let x = 1;",
                "        let mut y: i32 = 2;",
                "        let _ = 1;",
                "        let $x = 1;",
                "        let value = 1;",
                '        let text = "let z = 1;";',
                "    };",
                "}",
                "pub fn outside() {",
                "    let x = 1;",
                "    drop(x);",
                "}",
            ),
        )
        self.assert_findings(
            [
                f"src/lib.rs:2: single-letter macro metavariable $x; {SPELL}",
                f"src/lib.rs:3: single-letter binding x; {SPELL}",
                f"src/lib.rs:4: single-letter binding y; {SPELL}",
            ]
        )

    def test_spelled_macro_names_pass(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "macro_rules! define {",
                "    ($name:ident, $kind:ty $(, $rest:tt)*) => {",
                "        pub fn $name<Item>(value: $kind) -> $crate::Wrapper<Item> {",
                "            $crate::wrap(value, $($rest)*)",
                "        }",
                "    };",
                "    ($_:expr) => {};",
                "}",
            ),
        )
        self.assert_clean()

    def test_spelled_names_and_wildcards_pass(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "pub struct View<'text, Item, const SIZE: usize> {",
                "    items: [&'text Item; SIZE],",
                "}",
                "impl View<'_, u8, 1> {",
                "    pub fn first(&self) -> &'static str {",
                '        "first"',
                "    }",
                "}",
                "pub fn apply<Func: Fn(u8) -> u8, Value: Into<Vec<u8>>, Count>(func: Func, value: Value) {",
                "    drop((func(1), value.into()));",
                "}",
            ),
        )
        self.assert_clean()

    def test_literals_are_not_names(self) -> None:
        self.write(
            "src/lib.rs",
            lines(
                "pub const LETTERS: [char; 2] = ['a', 'b'];",
                "pub const BYTE: u8 = b'c';",
                "pub const QUOTE: char = '\\'';",
                'pub const TEXT: &str = "fn pick<T>() and \'a: loop";',
                'pub const RAW: &str = r#"impl<K> for<\'b>"#;',
            ),
        )
        self.assert_clean()

    def test_comments_report_only_the_comment(self) -> None:
        self.write("src/lib.rs", lines("pub fn run() {}", "// fn pick<T>(value: T) {}"))
        self.assert_findings(["src/lib.rs:2: comment (GEN-29)"])

    def test_vendored_rust_keeps_upstream_names(self) -> None:
        self.write("vendor/lib.rs", lines("pub fn pick<T>(value: T) -> T {", "    value", "}"))
        self.write("third_party/view.rs", lines("pub struct View<'a> {", "    text: &'a str,", "}"))
        self.assert_clean()

    def test_other_languages_are_left_to_their_linters(self) -> None:
        self.write("src/app.ts", lines("export const pick = <T>(value: T): T => value;"))
        self.assert_clean()


if __name__ == "__main__":
    _ = unittest.main()
