import models.io.upbound.dev.meta.v1alpha1 as metav1alpha1

# One IAM role for several service accounts: spec.additionalServiceAccounts
# adds a PodIdentityAssociation for each of its entries to the one of
# spec.serviceAccount.
#
# The digits at the end of a name are the first 8 of the SHA-256 of
# "<cluster>-<XR>/<namespace>.<service account>".

_reader = "prod-loki-observability-loki-read-bb33bcf6"
_writer = "prod-loki-observability-loki-write-941c6378"
_long = "prod-loki-for-the-eastcoast-read-path-observability-pr-f873bed2"

_test = lambda name: str, overrides: {str:}, observed: [any], expected: [any] -> any {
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
            observedResources = observed
            assertResources = expected
        }
    }
}

# An association as the composition writes it, and nothing more: the keys of
# forProvider are asserted too.
_association = lambda name: str, resourceName: str, namespace: str, serviceAccount: str -> any {
    {
        apiVersion = "eks.aws.m.upbound.io/v1beta1"
        kind = "PodIdentityAssociation"
        metadata = {
            name = name
            annotations = {"crossplane.io/composition-resource-name" = resourceName}
        }
        spec.forProvider = {
            clusterName = "prod"
            region = "us-west-2"
            namespace = namespace
            serviceAccount = serviceAccount
            roleArnSelector = {
                matchControllerRef = True
                matchLabels = {"hops.ops.com.ai/podidentity" = "loki"}
            }
            "(sort(keys(@)))" = ["clusterName", "namespace", "region", "roleArnSelector", "serviceAccount"]
        }
    }
}

_first = _association("prod-loki", "pod-identity-association", "observability", "loki")
_both = [
    _association(_reader, "pod-identity-association-observability.loki-read", "observability", "loki-read")
    _association(_writer, "pod-identity-association-observability.loki-write", "observability", "loki-write")
]

# Without the XR's namespace the render does not see an observed resource, and
# does not say so.
_observed = lambda apiVersion: str, kind: str, name: str, resourceName: str, ready: str, atProvider: {str:} -> any {
    {
        apiVersion = apiVersion
        kind = kind
        metadata = {
            name = name
            namespace = "default"
            annotations = {"crossplane.io/composition-resource-name" = resourceName}
        }
        status = {
            conditions = [{type = "Ready", status = ready}, {type = "Synced", status = "True"}]
            atProvider = atProvider
        }
    }
}

_role_arn = "arn:aws:iam::123456789012:role/prod-loki"
_observed_role = _observed("iam.aws.m.upbound.io/v1beta1", "Role", "prod-loki", "pod-identity-role", "True", {arn = _role_arn})
_observed_association = lambda name: str, resourceName: str, ready: str, id: str -> any {
    _observed("eks.aws.m.upbound.io/v1beta1", "PodIdentityAssociation", name, resourceName, ready, {id = id, roleArn = _role_arn})
}

_usage = lambda name: str, association: str -> any {
    {
        apiVersion = "protection.crossplane.io/v1beta1"
        kind = "Usage"
        metadata.name = name
        spec = {
            replayDeletion = True
            of = {kind = "Role", resourceRef.name = "prod-loki"}
            by = {kind = "PodIdentityAssociation", resourceRef.name = association}
        }
    }
}

_xr = lambda status: {str:} -> any {
    {
        apiVersion = "aws.hops.ops.com.ai/v1alpha1"
        kind = "PodIdentity"
        metadata.name = "loki"
        status = status
    }
}

_accounts = [
    {name = "loki-read", namespace = "observability"}
    {name = "loki-write", namespace = "observability"}
]

_items = [
    # Without the field: the association there always was, and a status without
    # a word of others.
    _test("without-additional-service-accounts-unchanged", {}, [], [
        _first
        _xr({podIdentity = {"(sort(keys(@)))" = ["association", "clusterName", "region", "role", "serviceAccount"]}})
    ])

    # Two more accounts of the same role.
    _test("two-additional-service-accounts", {additionalServiceAccounts = _accounts}, [], [_first] + _both)

    # The same in another order: every name stays.
    _test("reordered-additional-service-accounts-keep-their-names", {
        additionalServiceAccounts = [_accounts[1], _accounts[0]]
    }, [], [_first] + _both)

    # association.create is about spec.serviceAccount's association only.
    _test("association-create-false-keeps-the-additional-ones", {
        association.create = False
        additionalServiceAccounts = _accounts
    }, [], _both)

    # Namespace and account joined by hyphens read the same; the digits differ.
    _test("ambiguous-additional-service-accounts-get-two-names", {
        additionalServiceAccounts = [
            {name = "loki-read", namespace = "observability"}
            {name = "read", namespace = "observability-loki"}
        ]
    }, [], [
        _both[0]
        _association("prod-loki-observability-loki-read-e6faa66c", "pod-identity-association-observability-loki.read", "observability-loki", "read")
    ])

    # Names that would be longer than 63 characters are cut, and never end in
    # "-" or "." before the digits. The composition resource name is whole.
    _test("long-additional-service-account-gets-a-short-name", {
        additionalServiceAccounts = [
            {name = "loki-compaction.retention-and-deletes", namespace = "observability-production-eu"}
        ]
    }, [], [
        _association(
            "prod-loki-observability-production-eu-loki-compaction-3f2939cc",
            "pod-identity-association-observability-production-eu.loki-compaction.retention-and-deletes",
            "observability-production-eu",
            "loki-compaction.retention-and-deletes"
        )
    ])

    # The same under a long XR name, with the Usage, whose name is cut too.
    _test("long-name-gets-short-additional-names", {
        additionalServiceAccounts = [
            {name = "loki-compaction.retention-and-deletes", namespace = "observability-production-eu"}
        ]
    }, [
        _observed_role
        _observed_association(_long, "pod-identity-association-observability-production-eu.loki-compaction.retention-and-deletes", "True", "a-1")
    ], [
        {
            apiVersion = "eks.aws.m.upbound.io/v1beta1"
            kind = "PodIdentityAssociation"
            metadata = {name = _long, "(length(name))" = 63}
            spec.forProvider.serviceAccount = "loki-compaction.retention-and-deletes"
        }
        {
            apiVersion = "protection.crossplane.io/v1beta1"
            kind = "Usage"
            metadata = {name = "loki-for-the-eastcoast-delete-association-f873bed2-before-role", "(length(name) <= `63`)" = True}
            spec.by.resourceRef.name = _long
        }
    ]) | {spec.xr.metadata.name = "loki-for-the-eastcoast-read-path"}

    # An import of each: its id, and what the composition does not write.
    # spec.association.forProvider and spec.tags reach neither.
    _test("import-additional-service-accounts", {
        managementPolicies = ["Observe"]
        role = {externalName = "legacy-loki", forProvider.tags = {}}
        association = {externalName = "a-0123456789abcdef0", forProvider = {disableSessionTags = True, tags = {of = "loki"}}}
        additionalServiceAccounts = [
            _accounts[0] | {association = {externalName = "a-0123456789abcdef1", forProvider = {tags = {}}}}
            _accounts[1] | {association = {
                externalName = "a-0123456789abcdef2"
                forProvider = {
                    disableSessionTags = True
                    targetRoleArn = "arn:aws-us-gov:iam::210987654321:role/teams/platform/loki"
                    tags = {"cost center" = "123"}
                }
            }}
        ]
    }, [], [
        {
            apiVersion = "eks.aws.m.upbound.io/v1beta1"
            kind = "PodIdentityAssociation"
            metadata = {name = _reader, annotations = {"crossplane.io/external-name" = "a-0123456789abcdef1"}}
            spec = {
                managementPolicies = ["Observe"]
                forProvider = {
                    "(length(tags))" = 0
                    "(sort(keys(@)))" = ["clusterName", "namespace", "region", "roleArnSelector", "serviceAccount", "tags"]
                }
            }
        }
        {
            apiVersion = "eks.aws.m.upbound.io/v1beta1"
            kind = "PodIdentityAssociation"
            metadata = {name = _writer, annotations = {"crossplane.io/external-name" = "a-0123456789abcdef2"}}
            spec = {
                managementPolicies = ["Observe"]
                forProvider = {
                    serviceAccount = "loki-write"
                    disableSessionTags = True
                    targetRoleArn = "arn:aws-us-gov:iam::210987654321:role/teams/platform/loki"
                    tags = {"cost center" = "123"}
                    "(length(tags))" = 1
                }
            }
        }
    ])

    # Everything ready: each association is deleted before the role, and the
    # status tells them apart.
    _test("additional-associations-are-protected-and-reported", {additionalServiceAccounts = _accounts}, [
        _observed_role
        _observed_association("prod-loki", "pod-identity-association", "True", "a-0")
        _observed_association(_reader, "pod-identity-association-observability.loki-read", "True", "a-1")
        _observed_association(_writer, "pod-identity-association-observability.loki-write", "True", "a-2")
    ], [_first] + _both + [
        _usage("loki-delete-association-before-role", "prod-loki")
        _usage("loki-delete-association-bb33bcf6-before-role", _reader)
        _usage("loki-delete-association-941c6378-before-role", _writer)
        _xr({podIdentity = {
            association = {id = "a-0", ready = True}
            additionalAssociations = [
                {namespace = "observability", serviceAccount = "loki-read", name = _reader, id = "a-1", roleArn = _role_arn, ready = True}
                {namespace = "observability", serviceAccount = "loki-write", name = _writer, id = "a-2", roleArn = _role_arn, ready = True}
            ]
        }})
    ])

    # One that is not ready, or not there yet, holds the XR back and stays in
    # the render: what is left out of a render is deleted.
    _test("additional-association-not-ready-stays", {additionalServiceAccounts = _accounts}, [
        _observed_role
        _observed_association("prod-loki", "pod-identity-association", "True", "a-0")
        _observed_association(_reader, "pod-identity-association-observability.loki-read", "False", "a-1")
    ], [_first] + _both + [
        _usage("loki-delete-association-before-role", "prod-loki")
        _xr({
            podIdentity = {
                association.ready = True
                additionalAssociations = [
                    {id = "a-1", ready = False}
                    {id = "", roleArn = _role_arn, ready = False}
                ]
            }
            "(conditions[?type == 'Ready'].status)" = ["False"]
        })
    ])
]

items = _items
