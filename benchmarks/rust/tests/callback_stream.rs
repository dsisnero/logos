use logos::Logos;

#[derive(Debug, PartialEq, Logos)]
#[logos(error(String, callback = |lexer| lexer.slice().to_owned()))]
#[logos(skip r"[ ]+")]
#[logos(skip("~", callback = |lexer| lexer.bump(1)))]
enum Token {
    #[token("+")]
    Plus,
    #[token("!", callback = |_| { Err::<(), String>("rejected".to_owned()) })]
    Bang,
    #[token("?", |_| false)]
    Question,
    #[regex("[0-9]+", |lexer| lexer.slice().parse::<i32>().unwrap())]
    Number(i32),
}

#[test]
fn callback_stream_matches_the_crystal_release_contract() {
    assert_eq!(
        Token::lexer("12 ~x+ 34 ! ? é")
            .spanned()
            .collect::<Vec<_>>(),
        vec![
            (Ok(Token::Number(12)), 0..2),
            (Ok(Token::Plus), 5..6),
            (Ok(Token::Number(34)), 7..9),
            (Err("rejected".to_owned()), 10..11),
            (Err("?".to_owned()), 12..13),
            (Err("é".to_owned()), 14..16),
        ],
    );
}
