# AWS EKS Pod Identity

A Crossplane configuration that provisions IAM roles and EKS Pod Identity associations for Kubernetes service accounts. Grant AWS permissions to workloads without hand-crafting IAM resources.

## Getting Started

### Prerequisites

- Amazon EKS cluster with Pod Identity agent installed
- Crossplane installed in your cluster
- Required providers: `provider-family-aws` (`^v2`), `provider-aws-iam` (`^v2`), `provider-aws-eks` (`^v2`)

### Installation

```yaml
apiVersion: pkg.crossplane.io/v1
kind: Configuration
metadata:
  name: aws-pod-identity
spec:
  package: ghcr.io/hops-ops/aws-pod-identity:latest
  packagePullSecrets:
    - name: ghcr
```

### Minimal Example

Create a Pod Identity for a service account with basic S3 read access:

```yaml
apiVersion: aws.hops.ops.com.ai/v1alpha1
kind: PodIdentity
metadata:
  name: my-app
  namespace: my-namespace
spec:
  clusterName: my-cluster
  region: us-west-2
  serviceAccount:
    name: my-app
    namespace: my-namespace
  inlinePolicy:
    - name: s3-read
      policy: |
        {
            "Version": "2012-10-17",
            "Statement": [{
                "Effect": "Allow",
                "Action": ["s3:GetObject"],
                "Resource": ["arn:aws:s3:::my-bucket/*"]
            }]
        }
```

This creates:
- An IAM role with EKS Pod Identity trust policy
- A Pod Identity Association linking the role to your service account

## Growing

### Adding Managed Policies

Attach AWS managed policies alongside inline policies:

```yaml
spec:
  managedPolicyArns:
    - arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy
    - arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy
```

### Custom Role Naming

Control the IAM role name:

```yaml
spec:
  rolePrefix: podid-        # Prepends to auto-generated name
  roleNameOverride: my-role # Or specify exact name
```

### Several Service Accounts, One Role

Give further service accounts of the same cluster the role as well:

```yaml
spec:
  serviceAccount:
    name: loki-read
    namespace: observability
  additionalServiceAccounts:
    - name: loki-write
      namespace: observability
    - name: loki-backup
      namespace: maintenance
```

Each entry gets a Pod Identity Association of its own. Its name comes from the
cluster, this resource, and the namespace and name of the service account, so
the order of the list does not matter. Every association is deleted before the
role, the XR is Ready once all of them are, and
`status.podIdentity.additionalAssociations` has the id, role ARN and readiness
of each.

- A service account can have one association per cluster: do not list the one in
  `serviceAccount` again.
- Moving a service account between `serviceAccount` and the list replaces its
  association: the old one is deleted, and EKS takes the new one after that.
- `association` (`create`, `externalName`, `forProvider`) is about
  `serviceAccount` only. With `create: false` the listed ones are still created.

### Permissions Boundaries

Enforce security boundaries on the IAM role:

```yaml
spec:
  permissionsBoundaryArn: arn:aws:iam::123456789012:policy/eks-permissions-boundary
```

### Custom Labels

Add labels to all managed resources for tracking and organization:

```yaml
spec:
  labels:
    team: platform
    app: loki
    cost-center: engineering
```

Default labels are automatically applied:
- `hops.ops.com.ai/managed: "true"`
- `hops.ops.com.ai/podidentity: <name>`

### Custom Provider Configuration

Use a specific AWS provider config:

```yaml
spec:
  providerConfigRef:
    name: shared-aws-provider
```

## Enterprise Scale

### Multiple Environments

Use namespace isolation with provider configs per environment:

```yaml
# Production
apiVersion: aws.hops.ops.com.ai/v1alpha1
kind: PodIdentity
metadata:
  name: my-app
  namespace: production
spec:
  clusterName: prod-cluster
  providerConfigRef:
    name: aws-prod
  labels:
    environment: production
  ...

# Staging
apiVersion: aws.hops.ops.com.ai/v1alpha1
kind: PodIdentity
metadata:
  name: my-app
  namespace: staging
spec:
  clusterName: staging-cluster
  providerConfigRef:
    name: aws-staging
  labels:
    environment: staging
  ...
```

### Orphan Protection

Prevent accidental AWS resource deletion by removing Delete from management policies:

```yaml
spec:
  managementPolicies:
    - Create
    - Observe
    - Update
    - LateInitialize
```

With this configuration, deleting the PodIdentity claim will NOT delete the underlying AWS resources.

## Import Existing

Adopt pre-existing IAM roles and Pod Identity associations into Crossplane management.

### Import Pattern

```yaml
apiVersion: aws.hops.ops.com.ai/v1alpha1
kind: PodIdentity
metadata:
  name: imported-workload
  namespace: default
spec:
  clusterName: my-cluster
  region: us-west-2
  # Orphan policy - resources persist after claim deletion
  managementPolicies:
    - Create
    - Observe
    - Update
    - LateInitialize
  serviceAccount:
    namespace: monitoring
    name: prometheus
  # Import existing IAM role by name
  role:
    externalName: my-existing-role
  # Import existing association by ID
  association:
    externalName: a-0123456789abcdef0
  inlinePolicy:
    - name: monitoring
      policy: |
        ...
```

### Observe Only, With Zero Planned Change

To prove an existing role and association match before managing them, import
with `managementPolicies: ["Observe"]` and state what is in AWS today:

- `role.externalName`: the role's name in AWS. `association.externalName`: the
  association id (`a-...`).
- `role.forProvider`: each key replaces the whole value the composition writes
  for that key (`assumeRolePolicy`, `inlinePolicy`, `managedPolicyArns`,
  `permissionsBoundary`, `tags`) or adds one it does not write (`path`,
  `description`, ...). `forProvider.tags` is the complete tag map of the role:
  it replaces `Name`, the `hops.ops.com.ai/*` tags and `spec.tags`. Use
  `tags: {}` for a role with no tags. Leave `forProvider` out to keep the
  composition's values.
- `association.forProvider`: the same for the association
  (`disableSessionTags`, `policy`, `tags`, `targetRoleArn`). The composition
  writes none of these, so what the live association has must be stated, or the
  provider removes it once it manages the association. `tags` is its complete
  tag map; `spec.tags` does not reach the association.

```yaml
spec:
  managementPolicies: ["Observe"]
  role:
    externalName: legacy-external-dns-pod-identity
    forProvider:
      path: /eks/
      tags:
        Team: platform
  association:
    externalName: a-0123456789abcdef0
    forProvider:
      disableSessionTags: true
      targetRoleArn: arn:aws:iam::210987654321:role/dns-zone-editor
      tags:
        Team: platform
```

A role that several associations of one cluster use is stated once. One of its
service accounts is `serviceAccount`, the others are
`additionalServiceAccounts`, each with an `association.externalName` and
`association.forProvider` of its own, which mean what they mean above:

```yaml
spec:
  additionalServiceAccounts:
    - namespace: batch
      name: importer
      association:
        externalName: a-0123456789abcdef1
        forProvider:
          tags: {}
```

A role with associations in more than one cluster cannot be stated: a
PodIdentity has one cluster, and two of them would both own the role.

See `examples/podidentities/import-observe.yaml`,
`examples/podidentities/import-observe-association.yaml` and
`examples/podidentities/import-observe-shared-role.yaml`. Managed policies are the
role's `managedPolicyArns`; this package renders no separate policy
attachments.

### Getting External Names

After initial creation (or to find existing resources):

```bash
# IAM Role external name (the role name)
kubectl get role <name> -o jsonpath='{.metadata.annotations.crossplane\.io/external-name}'

# Pod Identity Association ID
kubectl get podidentityassociation <name> -o jsonpath='{.status.atProvider.id}'
```

## Development

```bash
make render:all   # Render all examples
make validate:all # Validate against schemas
make test         # Run unit tests
make e2e          # Run E2E tests
make publish tag=v1.0.0  # Build and push package
```

## License

Apache-2.0
