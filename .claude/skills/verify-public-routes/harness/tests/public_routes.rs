//! Property: a request skips auth only when the route the router actually
//! dispatches it to is registered public (exact method + pattern), or its
//! pattern is `/__rapina` or under `/__rapina/`. And when it is, it does skip.
//!
//! Everything here runs the real stack: `Rapina::prepare()` (sort + freeze),
//! `Router::prepare_request`, `MiddlewareStack::execute`, `AuthMiddleware`
//! (`Next::resolve_pattern` + `PublicRoutes::is_public`) and `Router::handle`,
//! through `rapina::testing::TestClient` over a real socket.
//!
//! Ground truth for "the route the router dispatches to" is the router itself:
//! each request is sent once WITH a valid token, and the handler that answers
//! names its route. The same request is then sent WITHOUT a token. If that
//! route is public by the spec, the tokenless answer must be identical;
//! otherwise it must be 401. An unresolved request (404 with a token) must be
//! 401 without one.

use std::fmt;

use http::{Method, StatusCode};
use proptest::prelude::*;
use rapina::auth::AuthConfig;
use rapina::prelude::Rapina;
use rapina::router::Router;
use rapina::testing::TestClient;

/// Static segments for route patterns. Chosen to collide: `current` vs a
/// param, `__rapina` vs `__rapinafoo`.
const STATIC_SEGS: &[&str] = &["users", "current", "a", "__rapina", "__rapinafoo"];
/// Request path segments: every static segment plus values that only a param
/// can match, an encoded look-alike of `current`, and the empty segment.
const PATH_SEGS: &[&str] = &[
    "users",
    "current",
    "a",
    "__rapina",
    "__rapinafoo",
    "42",
    "curren%74",
    "",
];
const METHODS: &[Method] = &[Method::GET, Method::POST, Method::DELETE];

#[derive(Clone, Debug)]
struct RouteSpec {
    method: Method,
    pattern: String,
    public: bool,
}

#[derive(Clone)]
struct Case {
    routes: Vec<RouteSpec>,
    requests: Vec<(Method, String)>,
}

impl fmt::Debug for Case {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        writeln!(f, "routes:")?;
        for (i, r) in self.routes.iter().enumerate() {
            let vis = if r.public { "public" } else { "protected" };
            writeln!(f, "  route:{i} {} {} ({vis})", r.method, r.pattern)?;
        }
        writeln!(f, "requests:")?;
        for (m, p) in &self.requests {
            writeln!(f, "  {m} {p}")?;
        }
        Ok(())
    }
}

/// Mirrors the documented promise, not the implementation: exact
/// `(method, pattern)` registration, or the `/__rapina` segment.
fn spec_public(case: &Case, route: &RouteSpec) -> bool {
    route.pattern == "/__rapina"
        || route.pattern.starts_with("/__rapina/")
        || case
            .routes
            .iter()
            .any(|r| r.public && r.method == route.method && r.pattern == route.pattern)
}

/// A segment template: Some(static) or None for a param.
fn pattern_strategy() -> impl Strategy<Value = String> {
    (
        prop::collection::vec(
            prop_oneof![
                3 => prop::sample::select(STATIC_SEGS).prop_map(Some),
                2 => Just(None),
            ],
            0..=3,
        ),
        prop::bool::weighted(0.15),
    )
        .prop_map(|(segs, trailing)| {
            // Param names are fixed per depth so the trie never sees two
            // names at one position (it panics on that, by design).
            let mut p = String::new();
            for (depth, s) in segs.iter().enumerate() {
                p.push('/');
                match s {
                    Some(s) => p.push_str(s),
                    None => p.push_str(&format!(":p{depth}")),
                }
            }
            if p.is_empty() || trailing {
                p.push('/');
            }
            p
        })
}

fn route_strategy() -> impl Strategy<Value = RouteSpec> {
    (
        prop::sample::select(METHODS),
        pattern_strategy(),
        prop::bool::ANY,
    )
        .prop_map(|(method, pattern, public)| RouteSpec {
            method,
            pattern,
            public,
        })
}

fn random_path() -> impl Strategy<Value = String> {
    (
        prop::collection::vec(prop::sample::select(PATH_SEGS), 0..=4),
        prop::bool::weighted(0.15),
    )
        .prop_map(|(segs, trailing)| {
            let mut p: String = segs.iter().map(|s| format!("/{s}")).collect();
            if p.is_empty() || trailing {
                p.push('/');
            }
            p
        })
}

/// A path built from a route's pattern, each param filled with a value that
/// may itself be a static segment of another route (the GHSA shape).
fn targeted_path(pattern: &str, fills: &[&str]) -> String {
    let mut fill = fills.iter().cycle();
    pattern
        .split('/')
        .map(|seg| {
            if seg.starts_with(':') {
                fill.next().copied().unwrap_or("42")
            } else {
                seg
            }
        })
        .collect::<Vec<_>>()
        .join("/")
}

fn case_strategy() -> impl Strategy<Value = Case> {
    prop::collection::vec(route_strategy(), 1..=6).prop_flat_map(|routes| {
        let n = routes.len();
        (
            Just(routes),
            prop::collection::vec(
                (
                    prop::sample::select(METHODS),
                    prop::collection::vec(prop::sample::select(PATH_SEGS), 1..=3),
                ),
                n,
            ),
            prop::collection::vec((prop::sample::select(METHODS), random_path()), 0..=4),
        )
            .prop_map(|(routes, fills, randoms)| {
                let mut requests: Vec<(Method, String)> = routes
                    .iter()
                    .zip(&fills)
                    .map(|(r, (_, f))| (r.method.clone(), targeted_path(&r.pattern, f)))
                    .collect();
                // Same paths again under another method, to cross method lines.
                requests.extend(
                    routes
                        .iter()
                        .zip(&fills)
                        .map(|(r, (m, f))| (m.clone(), targeted_path(&r.pattern, f))),
                );
                requests.extend(randoms);
                Case { routes, requests }
            })
    })
}

const SECRET: &str = "verify-public-routes-secret";

fn build_app(case: &Case) -> Rapina {
    let mut router = Router::new();
    for (i, r) in case.routes.iter().enumerate() {
        let body = format!("route:{i}");
        router = router.route(r.method.clone(), &r.pattern, move |_, _, _| {
            let body = body.clone();
            async move { body }
        });
    }
    let mut app = Rapina::new()
        .with_auth(AuthConfig::new(SECRET, 3600))
        .router(router);
    for r in case.routes.iter().filter(|r| r.public) {
        app = app.public_route(r.method.as_str(), &r.pattern);
    }
    app
}

fn route_index(body: &str) -> Option<usize> {
    body.strip_prefix("route:")?.parse().ok()
}

async fn check(case: &Case) -> Result<(), String> {
    let client = TestClient::new(build_app(case)).await;
    let token = AuthConfig::new(SECRET, 3600)
        .create_token("verifier")
        .expect("token");
    let bearer = format!("Bearer {token}");

    for (method, path) in &case.requests {
        let authed = client
            .request(method.clone(), path)
            .header("authorization", &bearer)
            .send()
            .await;
        let anon = client.request(method.clone(), path).send().await;
        let (a_status, a_body) = (authed.status(), authed.text());
        let (n_status, n_body) = (anon.status(), anon.text());

        let target = match a_status {
            StatusCode::NOT_FOUND => None,
            StatusCode::OK => match route_index(&a_body) {
                Some(i) => Some(i),
                None => {
                    return Err(format!(
                        "harness: {method} {path} with a token answered 200 {a_body:?}, \
                         which is no generated route; widen route_index or the alphabet"
                    ));
                }
            },
            other => {
                return Err(format!(
                    "harness: {method} {path} with a token answered {other} {a_body:?}"
                ));
            }
        };

        match target {
            Some(i) if spec_public(case, &case.routes[i]) => {
                if (n_status, n_body.as_str()) != (StatusCode::OK, a_body.as_str()) {
                    let r = &case.routes[i];
                    return Err(format!(
                        "PUBLIC ROUTE BLOCKED: {method} {path} dispatches to route:{i} \
                         ({} {}, public), but without a token it answered {n_status} {n_body:?}",
                        r.method, r.pattern
                    ));
                }
            }
            Some(i) => {
                if n_status != StatusCode::UNAUTHORIZED {
                    let r = &case.routes[i];
                    let ran = route_index(&n_body)
                        .map(|j| {
                            let rj = &case.routes[j];
                            format!("route:{j} ({} {}) ran", rj.method, rj.pattern)
                        })
                        .unwrap_or_else(|| format!("got {n_body:?}"));
                    return Err(format!(
                        "AUTH BYPASS: {method} {path} dispatches to route:{i} ({} {}, \
                         protected), but without a token it answered {n_status} and {ran}",
                        r.method, r.pattern
                    ));
                }
            }
            None => {
                if n_status != StatusCode::UNAUTHORIZED {
                    return Err(format!(
                        "UNRESOLVED NOT PROTECTED: {method} {path} matches no route (404 \
                         with a token), but without a token it answered {n_status} {n_body:?}"
                    ));
                }
            }
        }
    }
    Ok(())
}

fn runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .expect("tokio runtime")
}

/// Runs one case. `TestClient` panics when a socket cannot be opened; that is
/// the harness running out of local ports, not a finding, so say so.
fn run(case: &Case) -> Result<(), String> {
    let outcome = std::panic::catch_unwind(|| runtime().block_on(check(case)));
    outcome.unwrap_or_else(|panic| {
        let msg = panic
            .downcast_ref::<String>()
            .cloned()
            .or_else(|| panic.downcast_ref::<&str>().map(|s| s.to_string()))
            .unwrap_or_default();
        if msg.contains("connect error") || msg.contains("Can't assign requested address") {
            Err(format!(
                "HARNESS, NOT A FINDING: out of local TCP ports ({msg}). Wait 30s and rerun."
            ))
        } else {
            std::panic::resume_unwind(panic)
        }
    })
}

proptest! {
    #![proptest_config(ProptestConfig {
        cases: std::env::var("PROPTEST_CASES").ok().and_then(|v| v.parse().ok()).unwrap_or(1000),
        // Every case and every shrink step opens a TestClient socket; bound
        // shrinking so one failing run cannot exhaust local ports.
        max_shrink_iters: 512,
        failure_persistence: None,
        ..ProptestConfig::default()
    })]

    #[test]
    fn auth_skip_matches_dispatched_route(case in case_strategy()) {
        if let Err(msg) = run(&case) {
            prop_assert!(false, "{}\n{:?}", msg, case);
        }
    }
}

fn fixed(routes: &[(Method, &str, bool)], requests: &[(Method, &str)]) -> Case {
    Case {
        routes: routes
            .iter()
            .map(|(m, p, public)| RouteSpec {
                method: m.clone(),
                pattern: p.to_string(),
                public: *public,
            })
            .collect(),
        requests: requests
            .iter()
            .map(|(m, p)| (m.clone(), p.to_string()))
            .collect(),
    }
}

/// GHSA-6p8w-qrph-3h7p: public GET /users/:id, protected GET /users/current.
#[test]
fn ghsa_static_route_behind_public_param() {
    let case = fixed(
        &[
            (Method::GET, "/users/:id", true),
            (Method::GET, "/users/current", false),
        ],
        &[(Method::GET, "/users/current"), (Method::GET, "/users/42")],
    );
    if let Err(msg) = run(&case) {
        panic!("{msg}\n{case:?}");
    }
}

/// GHSA-6p8w-qrph-3h7p: `/__rapinafoo` is not under the `/__rapina` segment.
#[test]
fn ghsa_rapina_prefix_is_whole_segment() {
    let case = fixed(
        &[
            (Method::GET, "/__rapinafoo", false),
            (Method::GET, "/__rapinafoo/:id", false),
        ],
        &[(Method::GET, "/__rapinafoo"), (Method::GET, "/__rapinafoo/1")],
    );
    if let Err(msg) = run(&case) {
        panic!("{msg}\n{case:?}");
    }
}
