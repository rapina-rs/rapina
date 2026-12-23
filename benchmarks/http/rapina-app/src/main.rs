use rapina::prelude::*;

#[derive(Serialize, Deserialize, JsonSchema)]
#[schemars(crate = "rapina::schemars")]
struct Message {
    message: String,
}

#[derive(Serialize, JsonSchema)]
#[schemars(crate = "rapina::schemars")]
struct User {
    id: u64,
}

#[get("/plaintext")]
async fn plaintext() -> &'static str {
    "Hello, World!"
}

#[get("/json")]
async fn json() -> Json<Message> {
    Json(Message {
        message: "Hello, World!".into(),
    })
}

#[get("/users/:id")]
async fn user(Path(id): Path<u64>) -> Json<User> {
    Json(User { id })
}

#[post("/echo")]
async fn echo(body: Json<Message>) -> Json<Message> {
    body
}

#[tokio::main(worker_threads = 4)]
async fn main() -> std::io::Result<()> {
    let addr = std::env::args().nth(1).expect("missing listen address");
    Rapina::new().discover().listen(&addr).await
}
