# 32. Request contracts depend on their consumers

## Context

Package managers traverse dependency edges in one direction. When both the producer and the consumer of a request depend
on the contract package, dependency resolution stops at the contract and never reaches the consumer.

## Decision

The producer of a request depends on the request contract package, and the request contract package depends on the
component that consumes it. For response contracts, both producer and consumer depend on the response contract package.
No component depends on another component directly.

## Motivation

Dependency resolution walks the call chain from caller to responder through the contracts alone, without cycles and
without coupling components to one another.
