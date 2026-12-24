import NextImage from "next/image";
import { ebGaramond } from "@/app/fonts";
import { VerificationMemberCard } from "@/components/verification-member-card";

export function VerificationGuide() {
  return (
    <>
        <section className="bg-[#FBF9F9]">
          <div className="mx-auto grid w-full max-w-[1120px] gap-12 px-6 py-16 sm:px-8 lg:grid-cols-[1.08fr_0.92fr] lg:gap-16 lg:px-0 lg:py-20">
            <div>
              <h2 className={`${ebGaramond.className} text-[34px] font-medium not-italic leading-tight sm:text-[44px]`}>
                What a result shows
              </h2>

              <p className="mt-6 max-w-[510px] text-[17px] leading-8 text-[#5F4A4F]">
                <span className={`${ebGaramond.className} float-left mr-3 mt-1 text-[68px] font-semibold not-italic leading-[0.72] text-[#970E24]`}>
                  T
                </span>
                he minister&apos;s name, the ministry they serve in, their parish,
                and the date their registration is valid until. A registered
                result means the person currently has at least one active
                ministry registration.
              </p>
            </div>

            <div>
              <p className={`${ebGaramond.className} mb-3 text-[18px] font-medium not-italic uppercase tracking-[0.12em] text-[#5F4A4F]`}>
                Example result
              </p>

              <div className="border border-[#E6DADC] bg-[#FBF9F9] shadow-[0_12px_24px_-20px_rgba(58,0,16,0.4)]">
                <VerificationMemberCard
                  member={{
                    id: "sample-member",
                    first_name: "Maria",
                    last_name: "Santos",
                    parish: "San Roque Cathedral Parish",
                    member_ministries: [
                      {
                        id: "sample-ministry",
                        ministry: "Ministry of Lectors and Commentators",
                        status: "Renewed",
                        expiration_date: "2027-10-14",
                      },
                    ],
                  }}
                  active
                />
              </div>

              <p className="mt-3 text-[14px] leading-5 text-[#7A6C70]">
                Example only. Search the registry above for a current record.
              </p>
            </div>
          </div>
        </section>

        <section className="bg-[#3A0010] text-white">
          <div className="mx-auto grid w-full max-w-[1120px] items-center gap-10 px-6 py-16 sm:px-8 lg:grid-cols-[0.92fr_1.08fr] lg:gap-16 lg:px-0 lg:py-20">
            <div className="max-w-[590px]">
              <h2 className={`${ebGaramond.className} text-[38px] font-medium not-italic leading-tight sm:text-[44px]`}>
                If there is no result
              </h2>
              <p className="mt-5 text-[17px] leading-8 text-[#EBCDD5]">
                That does not always mean the person is not a minister. A
                registration may be recent, or the name may be spelled
                differently. Ask the commission first.
              </p>
              <p className={`${ebGaramond.className} mt-6 text-[24px] font-normal italic leading-8 text-white`}>
                Or write to{" "}
                <a
                  href="mailto:help@cowl-dok.online"
                  className="underline decoration-white/40 underline-offset-4 hover:decoration-white"
                >
                  help@cowl-dok.online
                </a>
              </p>
            </div>

            <figure className="overflow-hidden">
              <div className="aspect-[3/2] w-full">
                <NextImage unoptimized loading="eager" width={1342} height={894}
                  src="/images/church-facade-placeholder.svg"
                  alt=""
                  aria-hidden="true"
                  className="h-full w-full object-contain opacity-40"
                />
              </div>
            </figure>
          </div>
        </section>
    </>
  );
}
