/// What a person answered to one of an agent's questions.
struct Answer: Decodable, Equatable, Sendable {
    let question: String
    let answer: String
}
