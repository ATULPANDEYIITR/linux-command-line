# GitOps Fundamentals: Declarative Infrastructure Deployment and Reconciliation

## 1. Project Overview

This project demonstrates GitOps fundamentals through an independent deployment gate and infrastructure reconciliation simulator implemented in six technologies:

1. Python 3
2. JavaScript (Node.js)
3. C++17
4. Java 17
5. PostgreSQL

The sixth deliverable is this documentation.

The project models how infrastructure changes move from a version-controlled repository through pull request review, automated testing, branch protection, and deployment approval.

It also demonstrates how a GitOps controller responds when actual infrastructure differs from the desired configuration stored in Git.

## 2. Problem Statement

Traditional infrastructure management often involves manually changing servers, containers, networks, and cloud resources.

This creates several operational problems:

- Infrastructure changes may not be documented.
- Different environments may have inconsistent configurations.
- Manual deployment can introduce configuration errors.
- Unauthorized changes may bypass review.
- Infrastructure drift can remain undetected.
- Rollbacks and audit investigations become difficult.

GitOps addresses these problems by treating a version-controlled repository as the authoritative source of desired infrastructure configuration.

The project implements a policy evaluator that determines whether an infrastructure change is eligible for automated deployment.

## 3. GitOps Architecture

The modeled workflow follows this sequence:

1. An engineer updates infrastructure configuration in Git.
2. The engineer creates a pull request.
3. Automated validation checks the configuration.
4. CI executes automated tests.
5. Reviewers approve the pull request.
6. Branch protection enforces repository policies.
7. The approved pull request is merged.
8. A GitOps controller observes the updated desired state.
9. The controller synchronizes the infrastructure.
10. Continuous reconciliation detects and corrects configuration drift.

### Architecture Components

**Infrastructure Repository**

Stores declarative infrastructure definitions, application manifests, deployment configurations, and environment-specific settings.

**Pull Requests**

Provide a controlled mechanism for reviewing infrastructure changes before they enter the deployment branch.

**CI Pipeline**

Validates manifests, checks configuration consistency, executes tests, and detects potential deployment problems.

**Branch Protection**

Prevents unauthorized or unreviewed changes from entering protected branches.

**GitOps Controller**

Continuously compares the actual infrastructure state against the desired state stored in Git.

**Reconciliation**

Corrects differences between actual and desired infrastructure configurations.

## 4. Input Parameters

All five executable implementations use the same eight input parameters.

| Parameter | Data type | Description |
|---|---|---|
| manifest_valid | Boolean | Infrastructure manifest passes validation |
| tests_passed | Boolean | Automated CI tests pass |
| image_pinned | Boolean | Container image uses an immutable version or digest |
| protected_branch | Boolean | Target branch has protection enabled |
| pr_merged | Boolean | Pull request has been merged |
| approvals | Integer | Number of approvals received |
| required_approvals | Integer | Minimum required approvals |
| drift_detected | Boolean | Actual infrastructure differs from desired state |

All boolean inputs must be either true or false.

Approval counts must be non-negative integers.

## 5. Deployment Decision Logic

The evaluator checks six deployment requirements.

### Requirement 1: Manifest Validation

Infrastructure configuration must pass validation.

Invalid configuration blocks deployment.

### Requirement 2: Automated Testing

CI tests must pass before deployment is authorized.

Failed tests block deployment.

### Requirement 3: Immutable Image References

Container images must use immutable version references or cryptographic digests.

Floating references such as latest are not accepted by this project's policy.

### Requirement 4: Branch Protection

The target repository branch must have branch protection enabled.

### Requirement 5: Pull Request Merge

The infrastructure change must be merged before deployment.

### Requirement 6: Review Approvals

The received approval count must meet or exceed the required approval count.

### Decision Outcomes

| Status | Meaning | Action |
|---|---|---|
| BLOCKED | One or more deployment requirements failed | NONE |
| APPROVED_TO_DEPLOY | All requirements passed and no drift was detected | SYNC_DESIRED_STATE |
| DRIFT_RECONCILIATION | All requirements passed and infrastructure drift was detected | RECONCILE_DESIRED_STATE |

A blocked deployment always takes priority over drift reconciliation.

## 6. Implementation Details

### Python

The Python implementation uses:

- argparse for command-line argument handling.
- Type annotations for clearer interfaces.
- Strict boolean parsing.
- ValueError for invalid approval values.
- Dictionary-based result representation.
- json.dumps for structured output.

The implementation separates the deployment evaluation logic from command-line processing.

### JavaScript

The JavaScript implementation uses:

- Node.js runtime.
- Strict boolean conversion.
- Regular expressions for integer validation.
- Number.isSafeInteger for integer range protection.
- Array filtering for blocker identification.
- JSON.stringify for output generation.
- CommonJS module exports for reuse.

The evaluator can be imported by other JavaScript applications.

### C++17

The C++ implementation uses:

- Structures for input and result representation.
- std::vector for blocker collection.
- std::regex for numeric validation.
- std::stoull for safe integer conversion.
- Exception handling for invalid inputs.
- Explicit JSON string escaping.

The implementation does not require third-party JSON libraries.

### Java 17

The Java implementation uses:

- Records for immutable data structures.
- ArrayList for validation results.
- List.copyOf for immutable blocker collections.
- Regular expressions for numeric validation.
- Exception handling for invalid input.
- Structured JSON output.

The implementation uses Java 17 language features.

### PostgreSQL

The SQL implementation uses:

- A dedicated gitops schema.
- A reusable PL/pgSQL function.
- BOOLEAN and INTEGER parameter types.
- TEXT arrays for deployment blockers.
- Explicit NULL validation.
- PostgreSQL exceptions for invalid inputs.
- RETURN QUERY for structured results.

The function is marked IMMUTABLE because its output depends exclusively on its parameters and it does not access external state.

## 7. Execution Instructions

### Python

Requirements: Python 3.9 or later.

Save the first implementation as gitops.py.

Execute:

    python gitops.py true true true true true 2 2 false

### JavaScript

Requirements: Node.js 18 or later.

Save the second implementation as gitops.js.

Execute:

    node gitops.js true true true true true 2 2 false

### C++17

Requirements: GCC or another C++17-compatible compiler.

Save the third implementation as gitops.cpp.

Compile:

    g++ -std=c++17 -O2 -Wall -Wextra -pedantic gitops.cpp -o gitops

Execute on Linux:

    ./gitops true true true true true 2 2 false

Execute on Windows PowerShell:

    .\gitops.exe true true true true true 2 2 false

### Java 17

Requirements: JDK 17.

Save the fourth implementation as GitOps.java.

Compile:

    javac GitOps.java

Execute:

    java GitOps true true true true true 2 2 false

### PostgreSQL

Requirements: PostgreSQL 14 or later.

Save the fifth implementation as gitops.sql.

Execute using psql:

    psql -U postgres -d your_database -f gitops.sql

Alternatively, execute the SQL script through pgAdmin.

The script creates the gitops schema and evaluate_deployment function.

## 8. Sample Execution

Input:

    true true true true true 2 2 false

Expected result:

    {
        "workflow": "GitOps",
        "status": "APPROVED_TO_DEPLOY",
        "action": "SYNC_DESIRED_STATE",
        "deployment_allowed": true,
        "approvals": {
            "received": 2,
            "required": 2
        },
        "drift_detected": false,
        "blockers": []
    }

### Drift Detection Example

Input:

    true true true true true 2 2 true

Expected decision:

    DRIFT_RECONCILIATION

Expected action:

    RECONCILE_DESIRED_STATE

The deployment requirements are satisfied, but infrastructure drift has been detected.

The GitOps controller should reconcile the actual infrastructure with the desired configuration.

### Failed CI Example

Input:

    true false true true true 2 2 false

Expected decision:

    BLOCKED

Expected action:

    NONE

The automated testing requirement has failed, so deployment is not authorized.

## 9. Validation and Security Considerations

The implementations incorporate the following safeguards:

1. Strict boolean validation prevents arbitrary strings from being interpreted as valid flags.
2. Numeric validation prevents negative approval counts.
3. Integer range validation prevents overflow in C++, JavaScript, and Java.
4. Missing command-line arguments are rejected.
5. PostgreSQL rejects NULL deployment parameters.
6. Deployment blockers are collected instead of stopping at the first failed requirement.
7. Failed validation prevents deployment authorization.
8. Immutable image references reduce the risk of unexpected image changes.
9. Branch protection and approval requirements support controlled infrastructure changes.
10. Structured output makes results suitable for integration with automation systems.

### Important Production Considerations

This project is a policy evaluation simulator, not a production deployment controller.

A production GitOps environment must also implement:

- Authentication and authorization.
- Repository access controls.
- Secret management.
- Signed commits and image verification where required.
- Infrastructure manifest schema validation.
- Policy-as-code enforcement.
- Container vulnerability scanning.
- Audit logging.
- Deployment health checks.
- Monitoring and alerting.
- Rollback procedures.
- Controller reconciliation intervals.
- Concurrency control.
- Environment-specific deployment policies.

The simulator accepts validation results as inputs. It does not independently inspect repositories, execute CI pipelines, verify container signatures, or connect to cloud infrastructure.

A production implementation must obtain these results from trusted systems rather than user-supplied command-line values.

## 10. GitOps Repository Structure

A typical infrastructure repository can follow this structure:

    infrastructure-gitops/
    |
    |-- README.md
    |
    |-- clusters/
    |   |-- development/
    |   |   |-- kustomization.yaml
    |   |   |-- deployment.yaml
    |   |
    |   |-- staging/
    |   |   |-- kustomization.yaml
    |   |   |-- deployment.yaml
    |   |
    |   |-- production/
    |       |-- kustomization.yaml
    |       |-- deployment.yaml
    |
    |-- applications/
    |   |-- application-a/
    |   |   |-- base/
    |   |   |-- overlays/
    |   |
    |   |-- application-b/
    |       |-- base/
    |       |-- overlays/
    |
    |-- infrastructure/
    |   |-- networking/
    |   |-- storage/
    |   |-- monitoring/
    |
    |-- policies/
    |   |-- image-policy/
    |   |-- deployment-policy/
    |
    |-- .github/
        |-- workflows/
            |-- validate.yml

This is an illustrative repository layout. Actual directory conventions depend on the selected GitOps controller and infrastructure platform.

## 11. Suggested GitOps Tools

| Tool | Primary purpose |
|---|---|
| Git | Version control |
| GitHub / GitLab | Repository management and pull requests |
| GitHub Actions / GitLab CI | Automated testing and validation |
| Argo CD | Kubernetes continuous delivery |
| Flux CD | Kubernetes GitOps reconciliation |
| Terraform | Declarative infrastructure provisioning |
| OpenTofu | Open-source infrastructure as code |
| Kustomize | Kubernetes configuration customization |
| Helm | Kubernetes application packaging |
| Open Policy Agent | Policy enforcement |

Argo CD and Flux CD are GitOps controllers. Terraform and OpenTofu are infrastructure-as-code tools. These technologies can be integrated into a broader GitOps workflow, but they do not perform identical functions.

## 12. Complexity Analysis

Let:

- n = number of deployment validation conditions.
- b = number of failed validation conditions.

The implementation evaluates a fixed number of conditions.

| Implementation | Time complexity | Auxiliary space complexity |
|---|---|---|
| Python | O(n) | O(b) |
| JavaScript | O(n) | O(b) |
| C++17 | O(n) | O(b) |
| Java 17 | O(n) | O(b) |
| PostgreSQL | O(n) | O(b) |

For this implementation, n is six.

The blocker collection requires space proportional to the number of failed checks.

JSON output generation also requires space proportional to the output size.

The evaluation logic is efficient for a small deployment policy. More complex production policies may involve additional checks, external policy engines, repository APIs, and infrastructure state queries.

## 13. Learning Outcomes

After completing this project, learners should understand:

1. What GitOps means.
2. Why Git acts as the source of truth.
3. How declarative infrastructure differs from imperative operations.
4. How infrastructure repositories are organized.
5. How pull requests control infrastructure changes.
6. How automated CI checks support deployment safety.
7. Why branch protection is important.
8. How immutable container image references improve deployment reliability.
9. How approval policies control production changes.
10. How GitOps controllers synchronize desired and actual states.
11. What infrastructure drift means.
12. How automated reconciliation works.
13. How multiple programming languages can implement the same operational policy.

## 14. Future Extension Opportunities

The simulator can be extended into a complete GitOps learning platform by implementing:

- Real Git repository inspection.
- YAML manifest parsing.
- Kubernetes resource validation.
- GitHub and GitLab pull request integration.
- Automated CI workflow execution.
- Argo CD application synchronization.
- Flux CD reconciliation monitoring.
- Terraform plan evaluation.
- Open Policy Agent policy checks.
- Infrastructure drift reporting.
- Deployment history and audit trails.
- Multi-environment approval workflows.
- Automated rollback evaluation.
- Prometheus-based deployment monitoring.

## 15. Final Technical Objective

The central objective is to demonstrate that infrastructure deployment should follow a controlled, repeatable, auditable, and declarative process.

The Git repository defines the desired state. Pull requests provide review and approval. CI validates changes. Branch protection enforces repository rules. GitOps controllers synchronize infrastructure and continuously reconcile drift.

This project provides five independent implementations of the same deployment decision logic, creating a foundation for understanding GitOps operations, automation, infrastructure governance, and DevOps engineering.
