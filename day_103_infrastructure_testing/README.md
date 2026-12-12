# Infrastructure Testing and Security Policy Scanner

## 1. Project Overview

This project implements an automated infrastructure testing and security policy validation system.

It evaluates infrastructure resources against predefined security, operational, and configuration policies.

The system identifies insecure configurations before infrastructure deployment or during infrastructure audits.

The project provides five independent implementations:

1. Python 3
2. JavaScript (Node.js)
3. C++17
4. Java 17
5. PostgreSQL

Each implementation independently evaluates the same infrastructure security requirements.

## 2. Problem Statement

Infrastructure environments contain multiple resource types, including:

- Storage systems
- Databases
- Compute instances
- Containers
- Network resources

Incorrect infrastructure configurations can introduce security vulnerabilities, operational failures, and compliance risks.

Manual infrastructure reviews are time-consuming and inconsistent.

This project introduces automated infrastructure validation to identify policy violations systematically.

## 3. Project Objectives

- Validate infrastructure resource configurations.
- Detect publicly exposed resources.
- Verify encryption requirements.
- Validate audit logging configurations.
- Check infrastructure version pinning.
- Verify backup configurations.
- Identify invalid configuration records.
- Generate security findings.
- Calculate infrastructure compliance status.
- Support automated testing workflows.

## 4. Infrastructure Input Specification

All four programming-language implementations use the same pipe-separated input format.

Each line represents one infrastructure resource.

The format contains eight fields:

| Field | Description |
|---|---|
| resource_id | Unique infrastructure resource identifier |
| resource_type | Resource category |
| public | Internet exposure status |
| encrypted | Encryption at rest status |
| logging | Audit logging status |
| version_pinned | Version pinning status |
| backup | Backup configuration status |
| environment | Deployment environment |

Example input:

    storage-prod-01|storage|false|true|true|true|true|prod
    database-prod-01|database|false|true|true|true|true|prod
    compute-prod-01|compute|false|true|true|true|true|prod
    container-dev-01|container|false|true|true|true|true|dev
    network-prod-01|network|false|true|true|true|true|prod

Comments can begin with the # character.

Blank lines are ignored.

Boolean values must be either true or false.

Supported resource types:

- storage
- database
- compute
- container
- network

Supported environments:

- dev
- test
- staging
- prod

## 5. Security Policies

The scanner implements five independent policies.

### SEC001: Public Exposure Prevention

Requirement:

Infrastructure resources must not be directly exposed to the public internet.

Validation:

If public is true, the resource fails.

Severity: Critical.

### SEC002: Encryption at Rest

Requirement:

Storage and database resources must enable encryption at rest.

Validation:

If the resource type is storage or database and encrypted is false, the resource fails.

Severity: High.

### SEC003: Audit Logging

Requirement:

Every infrastructure resource must enable audit logging.

Validation:

If logging is false, the resource fails.

Severity: High.

### SEC004: Infrastructure Version Pinning

Requirement:

Compute and container resources must use pinned infrastructure versions.

Validation:

If the resource type is compute or container and version_pinned is false, the resource fails.

Severity: Medium.

### OPS001: Backup Configuration

Requirement:

Storage and database resources must have backup configurations enabled.

Validation:

If the resource type is storage or database and backup is false, the resource fails.

Severity: High.

## 6. Python Implementation

File:

    infrastructure_testing.py

Requirements:

- Python 3.9 or later.
- No third-party packages required.

Execution:

    python infrastructure_testing.py infrastructure.txt

Alternatively:

    python infrastructure_testing.py

The second command accepts infrastructure records through standard input.

The Python implementation uses:

- Dataclasses for resource representation.
- Sets for duplicate detection.
- Explicit input validation.
- Exception handling.
- Separate policy evaluation functions.
- Structured security findings.

## 7. JavaScript Implementation

File:

    infrastructure_testing.js

Requirements:

- Node.js 18 or later.
- No external npm packages required.

Execution:

    node infrastructure_testing.js infrastructure.txt

Standard input execution:

    node infrastructure_testing.js

The JavaScript implementation uses:

- ES6 classes.
- Set collections.
- Strict mode.
- Regular expressions.
- Node.js filesystem APIs.
- Explicit exception handling.
- Process exit codes.

## 8. C++17 Implementation

File:

    infrastructure_testing.cpp

Requirements:

- C++17-compatible compiler.
- GCC or Clang.

Compilation:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic infrastructure_testing.cpp -o infrastructure_testing

Execution:

    ./infrastructure_testing infrastructure.txt

The implementation uses:

- Structures for resource representation.
- Classes for scanner management.
- STL vectors.
- Unordered sets.
- String streams.
- Strongly typed boolean validation.
- Efficient identifier lookup.

## 9. Java 17 Implementation

File:

    InfrastructureTesting.java

Requirements:

- Java Development Kit 17 or later.

Compilation:

    javac InfrastructureTesting.java

Execution:

    java InfrastructureTesting infrastructure.txt

The implementation uses:

- Java records.
- Collections Framework.
- HashSet for duplicate detection.
- ArrayList for findings.
- Files API.
- BufferedReader.
- Explicit exception handling.

## 10. PostgreSQL Implementation

File:

    infrastructure_testing.sql

Requirements:

- PostgreSQL 14 or later.
- Database privileges to create schemas, tables, views, and indexes.

Create the database:

    createdb infrastructure_db

Execute the script:

    psql -U postgres -d infrastructure_db -f infrastructure_testing.sql

The SQL implementation creates:

1. infrastructure_resources
2. security_policies
3. policy_findings
4. infrastructure_policy_violations view

It also includes:

- Resource validation constraints.
- Unique resource identifiers.
- Foreign key relationships.
- Policy evaluation.
- Detailed security findings.
- Resource-level validation reports.
- Compliance percentage calculation.
- Performance indexes.
- Transaction management.

The sample dataset contains both compliant and non-compliant resources to demonstrate policy detection.

## 11. Automated Testing Workflow

The project follows this infrastructure testing workflow:

1. Collect infrastructure configuration records.
2. Validate the input structure.
3. Validate resource identifiers.
4. Validate resource types.
5. Validate environment values.
6. Validate boolean configuration fields.
7. Detect duplicate resources.
8. Execute security policy checks.
9. Record policy violations.
10. Generate the final validation report.

Expected workflow:

    Infrastructure Input
            |
            v
    Input Validation
            |
            v
    Resource Classification
            |
            v
    Security Policy Evaluation
            |
            v
    Violation Detection
            |
            v
    Compliance Reporting
            |
            v
       PASS / FAIL

## 12. Validation and Error Handling

The implementations include the following safeguards:

| Validation | Expected behavior |
|---|---|
| Missing input file | Reject execution |
| Incorrect field count | Reject affected record |
| Invalid resource ID | Reject affected record |
| Duplicate resource ID | Reject duplicate record |
| Unsupported resource type | Reject affected record |
| Invalid environment | Reject affected record |
| Invalid boolean | Reject affected record |
| Excessive line length | Reject affected record |
| Empty input | Return execution error |
| File larger than 5 MB | Reject input |
| More than 10,000 resources | Stop further processing |

Malformed records are not included in policy evaluation.

Other valid records continue to be scanned.

## 13. Security Considerations

The project incorporates basic security engineering practices:

- Strict input validation.
- Restricted resource identifier characters.
- Controlled resource types.
- Explicit boolean parsing.
- Duplicate identifier prevention.
- Input size restrictions.
- Maximum record limits.
- Parameterized SQL is recommended for future external ingestion.
- Database constraints enforce valid resource attributes.
- Transactional SQL execution.
- No execution of infrastructure commands.
- No modification of actual infrastructure resources.

The scanner is read-only with respect to infrastructure resources.

## 14. Complexity Analysis

Let:

- N = Number of infrastructure resources.
- P = Number of security policies.
- L = Maximum input record length.

Each resource is evaluated against a fixed number of policies.

Time complexity:

    O(N × P × L)

Since the number of policies is fixed at five:

    O(N × L)

For identifier validation, hash-based duplicate detection provides expected constant-time lookup.

Auxiliary space complexity:

    O(N × P)

This includes resource storage and recorded findings.

For fixed-size policy definitions, practical auxiliary space is:

    O(N)

The implementations also impose input size and resource count limits to prevent uncontrolled memory consumption.

## 15. Exit Codes

The four programming-language implementations use consistent exit-code conventions.

| Exit code | Meaning |
|---|---|
| 0 | All infrastructure policies passed |
| 1 | Infrastructure policy violations or invalid records detected |
| 2 | Execution or input processing error |

A successful execution does not automatically mean that an actual cloud deployment is secure. It means that the supplied resource records passed the implemented checks.

## 16. Performance and Engineering Considerations

The project uses:

- Efficient resource identifier lookups.
- Single-pass input processing.
- Independent policy evaluation.
- Bounded input processing.
- Structured findings.
- Database indexing.
- Database constraints.
- Transactional execution.
- Language-specific native data structures.

The implementations do not require external APIs, cloud credentials, or third-party libraries.

## 17. Important Technical Limitations

This project is an educational infrastructure policy testing framework.

It validates structured resource metadata rather than directly inspecting live cloud environments.

It does not currently:

- Parse Terraform HCL files.
- Execute Terraform plan operations.
- Scan Docker images.
- Inspect Kubernetes manifests.
- Evaluate IAM permissions.
- Perform network penetration testing.
- Identify vulnerabilities in operating system packages.
- Connect to AWS, Azure, or Google Cloud.
- Generate formal compliance certifications.

The version-pinning check uses the supplied version_pinned boolean. It does not independently inspect provider or module version declarations.

The public exposure check evaluates the supplied public flag. It does not discover indirect exposure through routing, firewall rules, or load balancers.

These limitations should be considered before using the scanner as a production security control.

## 18. Potential Extensions

The framework can be extended with:

- Terraform configuration testing.
- Open Policy Agent (OPA).
- Checkov integration.
- Trivy infrastructure scanning.
- Terrascan integration.
- Kubernetes security validation.
- Docker image security scanning.
- Cloud Security Posture Management.
- CI/CD pipeline integration.
- GitHub Actions automation.
- GitLab CI/CD integration.
- Security dashboards.
- JSON and CSV reporting.
- Historical compliance tracking.
- Risk scoring and remediation prioritization.

## 19. Learning Outcomes

This project demonstrates:

1. Infrastructure testing fundamentals.
2. Automated configuration validation.
3. Security policy enforcement.
4. Input validation and defensive programming.
5. Infrastructure compliance checks.
6. Secure database design.
7. Cross-language implementation.
8. Complexity analysis.
9. Automated security reporting.
10. DevSecOps testing principles.

## 20. Final Project Outcome

The project provides five independent implementations of a common infrastructure testing and security policy validation problem.

All implementations apply the same five security and operational policies, validate the same input format, identify configuration errors, and produce a pass-or-fail result.

It provides a foundation for further development into a Terraform-aware infrastructure testing framework and automated DevSecOps security pipeline.
