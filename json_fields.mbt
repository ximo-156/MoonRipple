///|
/// 配置和缓存共用的取值方法。类型不匹配时由调用方决定报错还是忽略缓存。
fn Json::as_object(self : Json) -> Map[String, Json]? {
  match self {
    Object(fields) => Some(fields)
    _ => None
  }
}

///|
fn Json::as_array(self : Json) -> Array[Json]? {
  match self {
    Array(items) => Some(items)
    _ => None
  }
}

///|
fn Json::as_string(self : Json) -> String? {
  match self {
    String(text) => Some(text)
    _ => None
  }
}

///|
fn Json::as_number(self : Json) -> Double? {
  match self {
    Number(value, ..) => Some(value)
    _ => None
  }
}

///|
fn Json::as_bool(self : Json) -> Bool? {
  match self {
    True => Some(true)
    False => Some(false)
    _ => None
  }
}
