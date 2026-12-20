use axum::{
    Json, Router,
    extract::Path,
    routing::{get, post},
};
use serde::{Deserialize, Serialize};

#[derive(Serialize, Deserialize)]
struct Message {
    message: String,
}

#[derive(Serialize)]
struct User {
    id: u64,
}

async fn plaintext() -> &'static str {
    "Hello, World!"
}

async fn json() -> Json<Message> {
    Json(Message {
        message: "Hello, World!".into(),
    })
}

async fn user(Path(id): Path<u64>) -> Json<User> {
    Json(User { id })
}

async fn echo(body: Json<Message>) -> Json<Message> {
    body
}

#[tokio::main(worker_threads = 4)]
async fn main() -> std::io::Result<()> {
    let addr = std::env::args().nth(1).expect("missing listen address");
    let app = Router::new()
        .route("/plaintext", get(plaintext))
        .route("/json", get(json))
        .route("/users/{id}", get(user))
        .route("/echo", post(echo));
    let listener = tokio::net::TcpListener::bind(addr).await?;
    axum::serve(listener, app).await
}
