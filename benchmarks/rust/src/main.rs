use logos::Logos;
use std::{env, hint::black_box};

const LINE: &str = include_str!("../../lexer_compare_input.txt");

#[derive(Debug, Logos)]
#[logos(skip r"[ \t\r\n]+")]
enum Token {
    #[token("let")]
    Let,
    #[token("=")]
    Equals,
    #[token(";")]
    Semicolon,
    #[regex("[A-Za-z_][A-Za-z0-9_]*")]
    Identifier,
    #[regex("[0-9]+")]
    Integer,
}

fn benchmark_source() -> String {
    let mixed = env::var("LOGOS_BENCH_MIXED_IDENTIFIER_BYTES").ok();
    let width = mixed
        .as_deref()
        .map(str::to_owned)
        .or_else(|| env::var("LOGOS_BENCH_IDENTIFIER_BYTES").ok());
    let Some(width) = width else {
        return LINE.repeat(1_000);
    };
    let width = width.parse::<usize>().expect("invalid identifier width");
    assert!(width > 0);
    let long_line = LINE.replacen("variable", &"x".repeat(width), 1);
    if mixed.is_some() {
        format!("{LINE}{long_line}").repeat(500)
    } else {
        long_line.repeat(1_000)
    }
}

fn stream_checksum(source: &str) -> u64 {
    Token::lexer(source)
        .spanned()
        .fold(0u64, |digest, (token, span)| {
            let tag = token.map_or(0, |value| value as u64 + 1);
            digest
                .wrapping_mul(31)
                .wrapping_add(tag)
                .wrapping_mul(31)
                .wrapping_add(span.start as u64)
                .wrapping_mul(31)
                .wrapping_add(span.end as u64)
        })
}

fn main() {
    let mut args = env::args().skip(1);
    let mode = args.next();
    if mode.as_deref() == Some("--spans") {
        for source in args {
            for (result, span) in Token::lexer(&source).spanned() {
                match result {
                    Ok(token) => println!("{token:?}@{}...{}", span.start, span.end),
                    Err(()) => println!("error@{}...{}", span.start, span.end),
                }
            }
            println!("EOF");
        }
        return;
    }

    let rounds = env::var("LOGOS_BENCH_ROUNDS")
        .unwrap_or_else(|_| "10".into())
        .parse::<usize>()
        .expect("LOGOS_BENCH_ROUNDS must be a nonnegative integer");
    let source = benchmark_source();
    if mode.as_deref() == Some("--source") {
        print!("{source}");
        return;
    }
    if mode.as_deref() == Some("--checksum") {
        let source = args.next().unwrap_or(source);
        let total = (0..rounds).fold(0u64, |sum, _| {
            sum.wrapping_add(stream_checksum(black_box(&source)))
        });
        println!("{total}");
        return;
    }
    let count: usize = (0..rounds)
        .map(|_| Token::lexer(black_box(source.as_str())).count())
        .sum();
    println!("{count}");
}
