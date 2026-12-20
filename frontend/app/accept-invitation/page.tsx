import AcceptInvitation from "./accept-invitation";

export default async function AcceptInvitationPage({
  searchParams,
}: {
  searchParams: Promise<{ invitation_id?: string }>;
}) {
  const params = await searchParams;
  return <AcceptInvitation invitationId={params.invitation_id ?? ""} />;
}
