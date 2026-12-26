import Foundation
import Testing
import VersoCore

struct CodeTests {
    @Test func snippets() {
        let examples: [(String, CodeKind)] = [
            ("https://api.example.org:8080/quiz?a=1&b=2\n", .link), ("http://localhost/test", .link),
            ("kubectl get pods -n quiz | grep Running", .code(.shell)), ("git status --short", .code(.shell)),
            ("kubectl rollout restart deployment/quiz", .code(.shell)),
            ("cat src/main.swift | grep func", .code(.shell)), ("make clean && make", .code(.shell)),
            ("class Example:\n    pass", .code(.python)), ("- name: one\n  port: 80", .code(.yaml)),
            ("#!/bin/zsh\nset -eu", .code(.shell)), ("curl -L https://example.org", .code(.shell)),
            ("const names = users.map(u => u.name);", .code(.javascript)), ("console.log('ready')", .code(.javascript)),
            ("export interface User { name: string }", .code(.typescript)), ("const id: number = 42", .code(.typescript)),
            ("def total(xs):\n    return sum(xs)", .code(.python)), ("from os import getenv", .code(.python)),
            ("public static void main(String[] args) {", .code(.java)), ("data class User(val id: Int)", .code(.kotlin)),
            ("func save(_ page: Page) throws {", .code(.swift)), ("let value = 42", .code(.swift)),
            ("package main\nfunc main() {}", .code(.go)), ("n, err := f.Read(p)", .code(.go)),
            ("pub fn read(path: &str) -> Result<()> {", .code(.rust)),
            ("#include <stdio.h>\nint main(void) { return 0; }", .code(.c)), ("std::vector<int> xs;", .code(.cpp)),
            ("select id, name\nfrom users where id = 1", .code(.sql)), ("UPDATE books SET name = 'Tea'", .code(.sql)),
            (#"{"name": "Tea", "ids": [1, 2]}"#, .code(.json)), ("[true, false]", .code(.json)),
            ("apiVersion: apps/v1\nkind: Deployment\nmetadata:\n  name: quiz", .code(.yaml)),
            ("<div class=\"box\">Hi</div>", .code(.html)), ("<?xml version=\"1.0\"?><a/>", .code(.xml)),
            (".card:hover { color: red; }", .code(.css)), ("FROM alpine:3.21 AS build\nRUN apk add git", .code(.dockerfile)),
            ("~~~python\nprint(42)\n~~~", .code(.markdown))
        ]
        for (text, kind) in examples { #expect(CodeKind.guess(text) == kind, "\(text)") }
    }

    @Test func ordinaryWords() {
        for text in [
            "git push is failing for me", "docker build is broken again", "npm install fails on my machine",
            "Select the best from below", "Create table reservations (5 people) for Friday", "class of 2020:",
            "make well-known changes to the plan", "cat and/or dog food", "make dinner & drinks for six",
            "class notes:\nbring them tomorrow", "- milk: 2\n- eggs: 12",
            "to: Anna\nsubject: lunch",
            "git push was rejected", "git status is slow", "git clone failed", "git pull has stopped working",
            "docker run is stuck", "docker compose was updated", "docker build fails", "docker logs are missing today",
            "npm start is stuck", "npm install failed", "npm test was flaky", "npm run is confusing",
            "brew install is broken", "pip install fails", "yarn install is slow", "helm install failed",
            "kubectl get was interrupted", "terraform plan failed", "git commit is pending", "git diff was blank",
            "Select the tickets from today", "Select a seat from below", "Select your meal from here",
            "Create table plans (family) for tomorrow", "class of seniors:", "class starts now:",
            "from: Jim\nto: Sam", "name: Lucy\ncity: Paris", "time: noon\nplace: home", "topic: books\nhost: Mia",
            "We need to switch (again) before Friday.", "if you can, return the book.", "class starts at 10",
            "from me to you", "git is handy for that.", "Select a book from the shelf.", "$ 25 for lunch", "Let us know what you think!", "Please copy {this} and [that].", "Home: 3 pm",
            "44 Green St, Apt 3B\nSan Francisco, CA 94103", "+1 (555) 123-4567", "hello@example.org",
            "https://example.org on Tuesday", "file:///tmp/list", "javascript:alert(42)", "https://me:pw@example.org",
            "2026-04-04T10:11:22Z INFO user_id=42 route=/home", "[ERROR] timeout\n  at foo(Bar.java:8)",
            "java.lang.IllegalArgumentException: bad id\n  at demo.Store.get(Store.java:4)",
            "Traceback (most recent call last):\n  File \"main.py\", line 2\n    print(a)\nNameError: a",
            "Error: missing\n    at run (/app/main.js:6:3)", "12:10:55 GET /quiz 200 13ms", "[] is empty"
        ] { #expect(CodeKind.guess(text) == .text, "\(text)") }
    }

    @Test func apostrophesAndLifetimes() {
        for language in [CodeKind.Language.html, .markdown, .yaml, .xml] {
            #expect(CodeColour.scan("Don't 42", language: language).map(\.role) == [.number])
        }
        #expect(CodeColour.scan("fn get<'a>(x: &'a str) { let y = 'a'; }", language: .rust).map(\.role) == [.keyword, .keyword, .string])
        #expect(CodeColour.scan("// Don't\nlet n = 1", language: .swift).map(\.role) == [.comment, .keyword, .number])
    }

    @Test func rolesAndOffsets() throws {
        let text = "🙂 let a = run (0x2a, \"\\\"//\", 3.5) /* x */ // hi\nlist[0]"
        let marks = CodeColour.scan(text, language: .swift)
        #expect(marks.map(\.role) == [.keyword, .name, .number, .string, .number, .comment, .comment, .name, .number])
        #expect(marks.map { (text as NSString).substring(with: $0.range) } == ["let", "run", "0x2a", "\"\\\"//\"", "3.5", "/* x */", "// hi", "list", "0"])
        #expect(CodeColour.scan("select 'a' -- 12", language: .sql).map(\.role) == [.keyword, .string, .comment])
        #expect(CodeColour.scan("# let\nprint('a')", language: .python).map(\.role) == [.comment, .name, .string])
        #expect(CodeColour.scan("<!-- 1 -->", language: .html).map(\.role) == [.comment])
        #expect(CodeColour.scan("/*/", language: .c).first?.range.length == 3)
        let shell = "kubectl rollout restart deploy/web -n staging\ngit status --short"
        let parts = CodeColour.scan(shell, language: .shell)
        #expect(parts.map { (shell as NSString).substring(with: $0.range) } == ["kubectl", "-n", "git", "--short"])
        let long = "'" + String(repeating: "🙂", count: 20_000) + "' let"
        let mark = try #require(CodeColour.scan(long, language: .swift).first)
        #expect(mark.range == NSRange(location: 0, length: 39_999))
    }
}
