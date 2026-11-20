// Built with the Token declaration from logos_rust/examples/json.rs.
use logos::Logos;

fn consume(source: &str, stream: bool) -> u64 {
    let mut digest = 0u64;
    for (result, span) in Token::lexer(source).spanned() {
        let mut payload = String::new();
        let mut value = 0;
        let tag = match result {
            Err(()) => 0,
            Ok(Token::Bool(b)) => {
                value = b as u64;
                if stream {
                    payload = b.to_string();
                }
                1
            }
            Ok(Token::BraceOpen) => 2,
            Ok(Token::BraceClose) => 3,
            Ok(Token::BracketOpen) => 4,
            Ok(Token::BracketClose) => 5,
            Ok(Token::Colon) => 6,
            Ok(Token::Comma) => 7,
            Ok(Token::Null) => 8,
            Ok(Token::Number(n)) => {
                value = n.to_bits();
                if stream {
                    payload = format!("{value:016x}");
                }
                9
            }
            Ok(Token::String(s)) => {
                value = s.len() as u64;
                if stream {
                    use std::fmt::Write;
                    for b in s.bytes() {
                        write!(payload, "{b:02x}").unwrap();
                    }
                }
                10
            }
        };
        if stream {
            println!(
                "{tag} {} {} {}",
                span.start,
                span.end,
                if payload.is_empty() { "-" } else { &payload }
            );
        }
        for field in [tag, span.start as u64, span.end as u64, value] {
            digest = digest.wrapping_mul(31).wrapping_add(field);
        }
    }
    digest
}

fn main() {
    let mut args = std::env::args().skip(1);
    let mode = args.next();
    if mode.as_deref() == Some("--stream") {
        consume(&args.next().unwrap(), true);
        return;
    }
    let source = std::fs::read_to_string("examples/example.json").unwrap();
    let rounds = std::env::var("LOGOS_BENCH_ROUNDS")
        .unwrap_or_else(|_| "1".into())
        .parse::<usize>()
        .unwrap();
    let mut total = 0u64;
    for _ in 0..rounds {
        let input = std::hint::black_box(source.as_str());
        total = total.wrapping_add(if mode.as_deref() == Some("--checksum") {
            consume(input, false)
        } else {
            Token::lexer(input).count() as u64
        });
    }
    println!("{total}");
}
