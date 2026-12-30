import models.io.upbound.dev.meta.v1alpha1 as metav1alpha1

# Importing an existing pod identity role with managementPolicies ["Observe"]
# must plan no change: role.forProvider and association.forProvider replace
# what the composition writes, key by key (tags: the whole tag map of that one
# resource).
#
# This package renders no RolePolicyAttachment: managed policies are the
# role's managedPolicyArns, so there is no attachment to find by external name.
#
# assertResources compares maps as subsets, so every exact tag map is
# asserted together with its size: "(length(tags))".

# Tag keys and values YAML would read as something else if written unquoted.
_odd_tags = {
    "aws:cloudformation:stack-name" = "eksctl-prod/cluster: 1"
    "team/owner" = "platform team"
    "cost center" = "123"
    "enabled" = "true"
    "empty" = ""
    "null" = "null"
    "version" = "1.30"
    "note" = "a: b #c, {d} [e] 'f' \"g\""
    "yes" = "no"
}

_stamped = {
    Name = "prod-loki"
    team = "platform"
    "hops.ops.com.ai/managed" = "true"
    "hops.ops.com.ai/podidentity" = "loki"
}

_test = lambda name: str, overrides: {str:}, roleForProvider: {str:} -> any {
    _composed(name, overrides, "iam.aws.m.upbound.io/v1beta1", "Role", roleForProvider)
}

_association_test = lambda name: str, overrides: {str:}, forProvider: {str:} -> any {
    _composed(name, overrides, "eks.aws.m.upbound.io/v1beta1", "PodIdentityAssociation", forProvider)
}

_composed = lambda name: str, overrides: {str:}, apiVersion: str, kind: str, forProvider: {str:} -> any {
    metav1alpha1.CompositionTest {
        metadata.name = name
        spec = {
            compositionPath = "apis/podidentities/composition.yaml"
            xrdPath = "apis/podidentities/definition.yaml"
            timeoutSeconds = 120
            validate = False
            xr = {
                apiVersion = "aws.hops.ops.com.ai/v1alpha1"
                kind = "PodIdentity"
                metadata = {name = "loki", namespace = "default"}
                spec = {
                    clusterName = "prod"
                    region = "us-west-2"
                    serviceAccount = {name = "loki", namespace = "observability"}
                    tags = {team = "platform"}
                } | overrides
            }
            assertResources = [
                {
                    apiVersion = apiVersion
                    kind = kind
                    metadata.name = "prod-loki"
                    spec.forProvider = forProvider
                }
            ]
        }
    }
}

_items = [
    # forProvider.tags is the whole tag map: nothing the composition stamps
    # survives, and odd strings arrive intact.
    _test("import-tags-replace-stamped-tags", {
        managementPolicies = ["Observe"]
        role = {externalName = "legacy-loki", forProvider.tags = _odd_tags}
    }, {
        tags = _odd_tags
        "(length(tags))" = len(_odd_tags)
    })

    # An imported role with no tags.
    _test("import-tags-empty", {
        managementPolicies = ["Observe"]
        role = {externalName = "legacy-loki", forProvider.tags = {}}
    }, {
        "(length(tags))" = 0
    })

    # No forProvider: exactly the tags the composition has always written.
    _test("tags-absent-unchanged", {}, {
        tags = _stamped
        "(length(tags))" = len(_stamped)
    })

    # Any other forProvider key replaces the composition's value too, or adds
    # one the composition does not write.
    _test("import-forprovider-replaces-fixed-values", {
        managementPolicies = ["Observe"]
        managedPolicyArns = ["arn:aws:iam::aws:policy/AmazonS3ReadOnlyAccess"]
        role = {
            externalName = "legacy-loki"
            forProvider = {
                assumeRolePolicy = """{"Version":"2012-10-17","Statement":[]}"""
                path = "/eks/"
                description = "Loki: chunks & ruler <storage>"
                managedPolicyArns = ["arn:aws-us-gov:iam::123456789012:policy/teams/platform/Loki"]
            }
        }
    }, {
        assumeRolePolicy = """{"Version":"2012-10-17","Statement":[]}"""
        path = "/eks/"
        description = "Loki: chunks & ruler <storage>"
        managedPolicyArns = ["arn:aws-us-gov:iam::123456789012:policy/teams/platform/Loki"]
        "(length(managedPolicyArns))" = 1
        tags = _stamped
        "(length(tags))" = len(_stamped)
    })

    # association.forProvider adds what the composition does not write; its
    # tags are the association's whole tag map, which spec.tags never reaches.
    _association_test("import-association-forprovider", {
        managementPolicies = ["Observe"]
        association = {
            externalName = "a-0123456789abcdef0"
            forProvider = {
                disableSessionTags = True
                policy = """{"Version":"2012-10-17","Statement":[]}"""
                targetRoleArn = "arn:aws-us-gov:iam::210987654321:role/teams/platform/loki"
                tags = _odd_tags
            }
        }
    }, {
        clusterName = "prod"
        namespace = "observability"
        serviceAccount = "loki"
        disableSessionTags = True
        policy = """{"Version":"2012-10-17","Statement":[]}"""
        targetRoleArn = "arn:aws-us-gov:iam::210987654321:role/teams/platform/loki"
        tags = _odd_tags
        "(length(tags))" = len(_odd_tags)
    })

    # A key the composition writes is replaced.
    _association_test("import-association-forprovider-replaces", {
        managementPolicies = ["Observe"]
        association = {externalName = "a-0123456789abcdef0", forProvider.serviceAccount = "loki-canary"}
    }, {
        serviceAccount = "loki-canary"
    })

    # No forProvider: the association gets what it always has, and no tags.
    _association_test("association-forprovider-absent-unchanged", {}, {
        "(sort(keys(@)))" = ["clusterName", "namespace", "region", "roleArnSelector", "serviceAccount"]
    })
]

items = _items
