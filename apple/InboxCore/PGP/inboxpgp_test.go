package inboxpgp

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"
	"time"
)

var keyTime = time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC).Unix()
var signTime = time.Date(2026, 1, 2, 0, 0, 0, 0, time.UTC).Unix()

func mustKey(t *testing.T, name, address string) *KeyPair {
	t.Helper()
	pair, err := GenerateKey(name, address, keyTime)
	if err != nil {
		t.Fatal(err)
	}
	return pair
}

func listOf(t *testing.T, armored ...string) *KeyList {
	t.Helper()
	list := EmptyKeyList()
	for _, key := range armored {
		if err := list.Add([]byte(key)); err != nil {
			t.Fatal(err)
		}
	}
	return list
}

func inspect(t *testing.T, data []byte) []keyInfo {
	t.Helper()
	described, err := InspectKeys(data, 0)
	if err != nil {
		t.Fatal(err)
	}
	var infos []keyInfo
	if err := json.Unmarshal(described, &infos); err != nil {
		t.Fatal(err)
	}
	return infos
}

func TestGeneratedKeys(t *testing.T) {
	pair := mustKey(t, "", "dev@hafa.cc")
	if !strings.Contains(pair.PublicKey, "BEGIN PGP PUBLIC KEY BLOCK") ||
		!strings.Contains(pair.PrivateKey, "BEGIN PGP PRIVATE KEY BLOCK") {
		t.Fatal("not armored")
	}
	public := inspect(t, []byte(pair.PublicKey))
	if len(public) != 1 || public[0].Private || !public[0].CanEncrypt ||
		public[0].Fingerprint != pair.Fingerprint || len(public[0].KeyIDs) != 2 ||
		len(public[0].CertifiedUserIDs) != 1 || public[0].UserIDs[0] != "<dev@hafa.cc>" {
		t.Fatalf("public %+v", public)
	}
	private := inspect(t, []byte(pair.PrivateKey))
	if len(private) != 1 || !private[0].Private || private[0].Locked {
		t.Fatalf("private %+v", private)
	}
	binary, _ := Dearmor(pair.PublicKey)
	if !bytes.Equal(public[0].Binary, binary) {
		t.Fatal("key bytes changed")
	}
	if public[0].Binary[0] != 0xC6 || !bytes.Contains(binary, []byte{0x16, 0x09, 0x2B}) {
		t.Fatalf("not an EdDSA legacy v4 key: % x", binary[:12])
	}
}

func TestEncryptDecrypt(t *testing.T) {
	alice := mustKey(t, "Alice Test", "test@hafa.cc")
	bob := mustKey(t, "Bob Test", "bob@example.com")
	carol := mustKey(t, "", "carol@example.org")
	armored, err := Encrypt([]byte("hello"), listOf(t, alice.PublicKey, bob.PublicKey),
		listOf(t, carol.PrivateKey, bob.PrivateKey), false, signTime)
	if err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		decrypt, status, failure string
		verify                   []string
	}{
		{alice.PrivateKey, StatusValid, "", []string{bob.PublicKey}},
		{bob.PrivateKey, StatusValid, "", []string{carol.PublicKey}},
		{alice.PrivateKey, StatusUnknownKey, "", nil},
		{alice.PrivateKey, StatusUnknownKey, "", []string{alice.PublicKey}},
		{carol.PrivateKey, "", FailureWrongKey, nil},
	}
	for index, testCase := range cases {
		result := Decrypt([]byte(armored), listOf(t, testCase.decrypt), listOf(t, testCase.verify...))
		if result.Status != testCase.status || result.Failure != testCase.failure {
			t.Fatalf("case %d: %+v", index, result)
		}
		if result.Failure == "" && string(result.Data) != "hello" {
			t.Fatalf("case %d: data %q", index, result.Data)
		}
	}
	unsigned, _ := Encrypt([]byte("x"), listOf(t, alice.PublicKey), nil, true, signTime)
	if result := Decrypt([]byte(unsigned), listOf(t, alice.PrivateKey), nil); result.Status != StatusUnsigned {
		t.Fatalf("unsigned %+v", result)
	}
	if result := Decrypt([]byte("nonsense"), listOf(t, alice.PrivateKey), nil); result.Failure != FailureMalformed {
		t.Fatalf("malformed %+v", result)
	}
	signature, err := SignDetached([]byte("over"), listOf(t, bob.PrivateKey), signTime)
	if err != nil {
		t.Fatal(err)
	}
	if result := VerifyDetached([]byte("over"), []byte(signature), listOf(t, bob.PublicKey)); result.Status != StatusValid {
		t.Fatalf("detached %+v", result)
	}
	if result := VerifyDetached([]byte("changed"), []byte(signature), listOf(t, bob.PublicKey)); result.Status != StatusInvalid {
		t.Fatalf("changed %+v", result)
	}
	if result := VerifyDetached([]byte("over"), []byte(signature), nil); result.Status != StatusUnknownKey {
		t.Fatalf("unknown %+v", result)
	}
}
