# CI/CD Fundamentals: Pipeline Automation Simulator

## 1. Project Overview

This project demonstrates the fundamental concepts of Continuous Integration (CI) and Continuous Delivery (CD) through five independent implementations:

1. Python
2. JavaScript
3. C++17
4. Java 17
5. PostgreSQL

Each implementation simulates an automated software delivery pipeline that processes source code through checkout, build, test, packaging, and deployment stages.

The objective is to understand how development teams automate software integration, validate code changes, generate deployment artifacts, and control software releases.

## 2. Problem Statement

Manual software integration and deployment introduce several operational problems:

- Build failures may remain undetected.
- Developers may integrate incompatible code changes.
- Automated tests may be skipped.
- Deployment may occur before validation is complete.
- Software artifacts may lack traceability.
- Pipeline failures may not be properly documented.

The solution implements a controlled CI/CD workflow that automatically executes predefined stages and prevents subsequent operations when critical validation fails.

## 3. CI/CD Concepts

### Continuous Integration

Continuous Integration is the practice of frequently integrating code changes into a shared repository.

Each integration can trigger automated operations such as:

- Source checkout.
- Dependency preparation.
- Compilation.
- Static analysis.
- Unit testing.
- Integration testing.

The objective is to identify problems early in the development process.

### Continuous Delivery

Continuous Delivery extends the integration process by preparing validated software for release.

A successful pipeline produces a deployable artifact. Deployment can then occur through an approved release process.

### Continuous Deployment

Continuous Deployment automatically releases validated changes into the target environment without requiring a separate manual release approval.

The simulator demonstrates automated deployment for successful changes on the main branch.

### Pipeline

A pipeline is an ordered collection of automated operations that process software changes.

The implemented workflow is:

Source Code → Checkout → Build → Test → Package → Deployment

### Build

The build stage transforms source code into an executable application or another deployable output.

### Testing

The testing stage validates application functionality and identifies defects.

### Artifact

An artifact is a packaged output produced by the build and packaging process.

The simulator generates a commit-specific artifact name.

### Deployment

Deployment makes a validated software artifact available in a target environment.

The simulator models deployment decisions rather than connecting to an actual production server.

## 4. System Architecture

The project follows a sequential pipeline architecture.

### Stage 1: Source Checkout

The pipeline identifies the source commit and simulates retrieving the corresponding source code.

### Stage 2: Build

The build stage checks whether the simulated application compilation succeeds.

If the build fails, subsequent stages are skipped.

### Stage 3: Automated Testing

The testing stage checks whether the simulated automated tests pass.

If testing fails, packaging and deployment are prevented.

### Stage 4: Artifact Packaging

A successful build and test process produces an artifact with a commit-specific identifier.

Example:

application-a1b2c3d4e5f6.tar.gz

### Stage 5: Deployment

Deployment requires:

- Successful build.
- Successful automated tests.
- Successful packaging.
- Deployment explicitly requested.
- Source branch set to main.

Deployment is skipped for other branches.

## 5. Implementation Details

### Python Implementation

The Python implementation uses:

- Dataclasses for structured pipeline records.
- Enumerations for pipeline states.
- Argument parsing for command-line configuration.
- UUIDs for execution identification.
- Logging for operational visibility.
- JSON serialization for machine-readable reports.
- Exception handling for invalid input and unexpected failures.

The implementation is compatible with Python 3.9 and later.

### JavaScript Implementation

The JavaScript implementation uses:

- ES6 classes.
- Node.js built-in crypto module.
- UUID generation.
- Object-based pipeline state management.
- Regular expressions for input validation.
- Structured exception handling.
- JSON reporting.

No external npm dependencies are required.

### C++17 Implementation

The C++ implementation uses:

- Enumerations for pipeline states.
- Structures for pipeline and stage records.
- Classes for execution management.
- Standard library regular expressions.
- Chrono for timestamps.
- Exception handling.
- Vectors for stage management.

It follows the C++17 standard.

### Java 17 Implementation

The Java implementation uses:

- Object-oriented design.
- Enums for pipeline states.
- Encapsulated stage and pipeline records.
- ArrayList for stage management.
- UUID for execution identifiers.
- Instant for timestamps.
- Pattern and Matcher for validation.
- Exception handling.

It requires Java 17 or later.

### PostgreSQL Implementation

The PostgreSQL implementation uses:

- A dedicated database schema.
- Relational tables for pipeline executions and stages.
- UUID-based pipeline identification.
- Foreign-key constraints.
- CHECK constraints.
- Database indexes.
- PL/pgSQL functions.
- Conditional stage execution.
- Aggregate reporting queries.

The database stores pipeline execution history and individual stage results.

## 6. Execution Instructions

### Python

Save the implementation as `cicd.py`.

Run:

    python cicd.py

Simulate build failure:

    python cicd.py --build-fail

Simulate test failure:

    python cicd.py --test-fail

Run without deployment:

    python cicd.py --no-deploy

Run on another branch:

    python cicd.py --branch feature/cicd

Generate JSON output:

    python cicd.py --json

### JavaScript

Save the implementation as `cicd.js`.

Run:

    node cicd.js

Simulate build failure:

    node cicd.js --build-fail

Simulate test failure:

    node cicd.js --test-fail

Run without deployment:

    node cicd.js --no-deploy

Generate JSON output:

    node cicd.js --json

Requirement: Node.js 18 or later.

### C++17

Save the implementation as `cicd.cpp`.

Compile using GCC:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic cicd.cpp -o cicd

Execute:

    ./cicd

On Windows PowerShell:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic cicd.cpp -o cicd.exe

    .\cicd.exe

Simulate a build failure:

    .\cicd.exe --build-fail

### Java 17

Save the implementation as `CICDPipeline.java`.

Compile:

    javac CICDPipeline.java

Execute:

    java CICDPipeline

Simulate test failure:

    java CICDPipeline --test-fail

Run without deployment:

    java CICDPipeline --no-deploy

### PostgreSQL

Requirements:

- PostgreSQL 14 or later.
- pgAdmin or psql.
- Permission to create schemas, tables, and functions.

Execute the complete SQL script in pgAdmin.

Alternatively, save it as `cicd.sql` and run:

    psql -U postgres -d postgres -f cicd.sql

The script creates the `cicd` schema, pipeline tables, execution function, sample pipeline records, and reporting queries.

The database user needs permission to create the required database objects.

## 7. Input Validation and Error Handling

The implementations validate the following inputs:

| Input | Validation |
|---|---|
| Commit identifier | 7-40 hexadecimal characters |
| Branch name | Restricted alphanumeric and Git-compatible characters |
| Build result | Boolean |
| Test result | Boolean |
| Deployment request | Boolean |

Additional protections include:

- Invalid command-line arguments are rejected.
- Missing argument values are detected.
- Pipeline execution stops after critical failures.
- Pending stages are explicitly marked as skipped.
- Deployment cannot proceed after failed testing.
- Feature branches cannot trigger the simulated deployment.
- SQL constraints protect stored records.
- Database foreign keys preserve execution relationships.

The implementations simulate pipeline operations. They do not execute arbitrary shell commands, compile external application source code, run a real test suite, upload artifacts, or contact deployment infrastructure.

## 8. Testing Scenarios

The following scenarios can be used to verify the implementation.

| Scenario | Build | Tests | Branch | Deployment | Expected Result |
|---|---|---|---|---|---|
| Successful pipeline | Pass | Pass | main | Requested | Success |
| Build failure | Fail | Not executed | main | Requested | Failed |
| Test failure | Pass | Fail | main | Requested | Failed |
| Feature branch | Pass | Pass | feature/cicd | Requested | Success, deployment skipped |
| CI only | Pass | Pass | main | Not requested | Success, deployment skipped |

### Expected Behaviour

**Successful pipeline**

All five stages execute successfully.

**Build failure**

The build stage fails. Testing, packaging, and deployment are skipped.

**Test failure**

The build succeeds, but testing fails. Packaging and deployment are skipped.

**Feature branch**

The integration and packaging stages succeed. Deployment is skipped because the branch is not main.

**CI without deployment**

The pipeline completes integration and packaging successfully without requesting deployment.

## 9. Complexity Analysis

Let:

- N represent the number of pipeline stages.
- E represent the number of pipeline executions stored in the database.

### Python, JavaScript, C++17 and Java 17

| Operation | Time Complexity |
|---|---|
| Pipeline initialization | O(N) |
| Stage execution | O(N) |
| Failure handling | O(N) |
| Report generation | O(N) |
| Pipeline state storage | O(N) |

The simulator has five fixed stages, making execution effectively constant time.

### PostgreSQL

| Operation | Expected Complexity |
|---|---|
| Pipeline record insertion | O(1) |
| Stage record insertion | O(N) |
| Stage status updates | Depends on indexes and execution plan |
| Pipeline lookup | O(log E) with suitable indexing |
| Pipeline history reporting | O(E log E) when sorting is required |
| Stage statistics | O(E × N) for a full history scan |

Actual database performance depends on table size, indexes, query plans, and database configuration.

## 10. Important Technical Considerations

### CI Versus CD

CI focuses on integrating and validating code changes.

CD focuses on preparing validated software for release or automatically deploying it.

### Continuous Delivery Versus Continuous Deployment

Continuous Delivery generally retains a release approval step.

Continuous Deployment automates the production release after all required checks pass.

### Artifact Management

Real pipelines should store artifacts in controlled repositories or registries.

Artifact identifiers should include commit references, version numbers, and build metadata.

### Security

Production CI/CD systems should implement:

- Secret management.
- Least-privilege permissions.
- Protected branches.
- Dependency vulnerability scanning.
- Software composition analysis.
- Signed artifacts.
- Build provenance.
- Secure runner environments.
- Deployment authorization.
- Audit logging.

Secrets should never be stored directly in source code or exposed in pipeline logs.

### Reliability

Production pipelines should also support:

- Build caching.
- Parallel testing.
- Retry policies.
- Timeouts.
- Rollback procedures.
- Deployment health checks.
- Environment isolation.
- Monitoring and alerting.

### Database Considerations

The PostgreSQL implementation stores simulated execution results.

A production implementation should also consider concurrent execution, immutable audit history, transaction isolation, retention policies, and restricted database permissions.

## 11. Real-World CI/CD Platforms

The concepts demonstrated in this project are applicable to:

- GitHub Actions
- GitLab CI/CD
- Jenkins
- Azure Pipelines
- CircleCI
- Bitbucket Pipelines
- AWS CodePipeline
- Google Cloud Build

These platforms provide infrastructure for automating real source-code integration, builds, tests, artifact storage, and deployment.

## 12. Learning Outcomes

After completing this project, learners should understand:

1. The difference between Continuous Integration and Continuous Delivery.
2. How automated software pipelines work.
3. How builds and automated tests fit into software delivery.
4. Why pipeline stages execute in a controlled sequence.
5. How failures affect subsequent pipeline operations.
6. How artifacts are generated and tracked.
7. How deployment gates control software releases.
8. How relational databases can store pipeline execution history.
9. How multiple programming languages can implement the same workflow.
10. How simulated pipelines can be extended into real CI/CD automation.

## 13. Future Enhancements

Potential extensions include:

- Git repository integration.
- Actual source-code compilation.
- Real unit and integration testing.
- Docker image creation.
- Container registry integration.
- GitHub Actions workflow automation.
- GitLab CI/CD pipeline configuration.
- Automated security scanning.
- Test coverage reporting.
- Cloud deployment.
- Kubernetes deployment.
- Deployment approval workflows.
- Pipeline execution dashboards.
- Build artifact version management.
- Automated rollback and recovery.

## 14. Final Project Structure

    CICD-FUNDAMENTALS/
    |
    |-- cicd.py
    |-- cicd.js
    |-- cicd.cpp
    |-- CICDPipeline.java
    |-- cicd.sql
    |
    |-- README.md

## 15. Conclusion

This project establishes a practical foundation for understanding CI/CD automation through independent implementations in four programming languages and PostgreSQL.

It demonstrates how software changes can move through a controlled delivery process, how automated validation prevents defective releases, and how execution history can be maintained for operational visibility.

The resulting architecture provides a starting point for implementing real-world DevOps workflows using GitHub Actions, GitLab CI/CD, Jenkins, Docker, and cloud deployment platforms.
