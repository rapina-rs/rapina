use http::Method;
use rapina::auth::AuthConfig;
use rapina::prelude::*;
use rapina::testing::TestClient;
use serde_json::{Value, json};

#[tokio::test]
async fn served_openapi_spec_documents_bearer_auth_when_auth_is_configured() {
    let router = Router::new().route(Method::GET, "/hello", |_, _, _| async { "hello" });
    let app = Rapina::new()
        .with_auth(AuthConfig::new("test-secret", 3600))
        .router(router)
        .openapi("auth-test", "1.0");
    let client = TestClient::new(app).await;
    let response = client.get("/__rapina/openapi.json").send().await;
    let json = response.json::<Value>();

    assert_eq!(
        json["components"]["securitySchemes"]["bearerAuth"]["scheme"],
        json!("bearer")
    );
    assert_eq!(json["security"], json!([{"bearerAuth": []}]));
    assert!(json["paths"]["/hello"]["get"]["responses"]["401"].is_object());
}
